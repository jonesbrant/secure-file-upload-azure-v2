"use strict";

const crypto = require("node:crypto");
const { DefaultAzureCredential } = require("@azure/identity");
const { BlobServiceClient } = require("@azure/storage-blob");
const { TableClient } = require("@azure/data-tables");
const nodemailer = require("nodemailer");

function createOtpStore(table) {
  const rowKey = address => crypto.createHash("sha256").update(address).digest("hex");
  return {
    async read(address) {
      try {
        const entity = await table.getEntity("otp", rowKey(address));
        if (entity.email !== address) throw new Error("OTP correlation mismatch.");
        return JSON.parse(entity.challenge);
      } catch (error) {
        if (error.statusCode === 404) return null;
        throw error;
      }
    },
    async write(address, challenge) {
      await table.upsertEntity({
        partitionKey: "otp", rowKey: rowKey(address), email: address,
        expiresUtc: new Date(challenge.expires).toISOString(), challenge: JSON.stringify(challenge)
      }, "Replace");
    },
    async purge(before) {
      for await (const entity of table.listEntities({
        queryOptions: { filter: `PartitionKey eq 'otp' and expiresUtc lt '${new Date(before).toISOString()}'` }
      })) {
        try {
          await table.deleteEntity(entity.partitionKey, entity.rowKey, { etag: entity.etag });
        } catch (error) {
          if (![404, 412].includes(error.statusCode)) throw error;
        }
      }
    }
  };
}

function createMailer(env, transportFactory = nodemailer.createTransport) {
  if (!env.SMTP_HOST || !env.SMTP_FROM) throw new Error("SMTP_HOST and SMTP_FROM are required.");
  if (Boolean(env.SMTP_USER) !== Boolean(env.SMTP_PASSWORD)) throw new Error("Configure both SMTP credentials or neither.");
  const port = Number(env.SMTP_PORT || 587);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error("Invalid SMTP port.");
  const transport = transportFactory({
    host: env.SMTP_HOST, port, secure: port === 465,
    requireTLS: true,
    tls: { minVersion: "TLSv1.2", rejectUnauthorized: true },
    ...(env.SMTP_USER ? { auth: { user: env.SMTP_USER, pass: env.SMTP_PASSWORD } } : {}),
    connectionTimeout: 15000, greetingTimeout: 15000, socketTimeout: 30000,
    logger: false, debug: false
  });
  return async (to, subject, plainText) => {
    const result = await transport.sendMail({ from: env.SMTP_FROM, to, subject, text: plainText });
    if (result.rejected?.length || result.accepted?.length !== to.length) {
      throw new Error("SMTP relay did not accept all recipients.");
    }
  };
}

function createServices(env) {
  const credential = new DefaultAzureCredential(
    env.AZURE_CLIENT_ID ? { managedIdentityClientId: env.AZURE_CLIENT_ID } : {}
  );
  const blobs = new BlobServiceClient(
    `https://${env.STORAGE_ACCOUNT_NAME}.blob.core.windows.net`, credential
  );
  const otpStore = createOtpStore(new TableClient(
    `https://${env.STORAGE_ACCOUNT_NAME}.table.core.windows.net`,
    env.OTP_TABLE_NAME || "OtpChallenges", credential
  ));
  const client = (container, name) => blobs.getContainerClient(container).getBlockBlobClient(name);
  const store = {
    async read(container, name) {
      try {
        return JSON.parse((await client(container, name).downloadToBuffer()).toString("utf8"));
      } catch (error) {
        if (error.statusCode === 404) return null;
        throw error;
      }
    },
    async write(container, name, value) {
      const body = JSON.stringify(value);
      await client(container, name).upload(body, Buffer.byteLength(body), {
        blobHTTPHeaders: { blobContentType: "application/json" }
      });
    },
    async remove(container, name) {
      await client(container, name).deleteIfExists({ deleteSnapshots: "include" });
    },
    async *list(container, prefix = "") {
      for await (const blob of blobs.getContainerClient(container).listBlobsFlat({ prefix })) {
        if (blob.name.endsWith(".json")) {
          const value = await store.read(container, blob.name);
          if (value) yield { name: blob.name, value };
        }
      }
    },
    async lock(key, operation) {
      const name = `locks/${crypto.createHash("sha256").update(key).digest("hex")}`;
      const blob = client("auth", name);
      try {
        await blob.upload("", 0, { conditions: { ifNoneMatch: "*" } });
      } catch (error) {
        if (![409, 412].includes(error.statusCode)) throw error;
      }
      const lease = blob.getBlobLeaseClient();
      try {
        await lease.acquireLease(60);
      } catch (error) {
        if (error.statusCode === 409) {
          error.status = 409;
          error.message = "Operation already in progress. Please retry.";
        }
        throw error;
      }
      let leaseFailed = false;
      const timer = setInterval(() => lease.renewLease().catch(() => { leaseFailed = true; }), 20000);
      timer.unref();
      try {
        const result = await operation();
        if (leaseFailed) throw new Error("Storage lock renewal failed.");
        return result;
      } finally {
        clearInterval(timer);
        await lease.releaseLease();
      }
    }
  };

  return { store, otpStore, blob: client, sendMail: createMailer(env), now: () => Date.now() };
}

module.exports = { createServices, createOtpStore, createMailer };
