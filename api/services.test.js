"use strict";

const { test } = require("node:test");
const assert = require("node:assert/strict");
const { createOtpStore, createMailer } = require("./services");

test("OTP table correlates normalized email with hashed challenge and handles missing rows", async () => {
  const entities = new Map();
  const table = {
    async getEntity(partition, row) {
      if (!entities.has(row)) throw Object.assign(new Error("Missing"), { statusCode: 404 });
      return entities.get(row);
    },
    async upsertEntity(entity, mode) { assert.equal(mode, "Replace"); entities.set(entity.rowKey, entity); }
  };
  const store = createOtpStore(table);
  assert.equal(await store.read("person@example.com"), null);
  const challenge = { digest: "hash-only", salt: "random-salt", expires: 12345, attempts: 2, used: false };
  await store.write("person@example.com", challenge);
  const row = [...entities.values()][0];
  assert.equal(row.email, "person@example.com");
  assert.match(row.rowKey, /^[a-f0-9]{64}$/);
  assert.deepEqual(await store.read("person@example.com"), challenge);
  row.email = "different@example.com";
  await assert.rejects(() => store.read("person@example.com"), /correlation/);
});

test("OTP expiry cleanup uses entity ETags and tolerates a concurrently refreshed row", async () => {
  const deleted = [];
  const store = createOtpStore({
    async *listEntities(options) {
      assert.equal(options.queryOptions.filter, "PartitionKey eq 'otp' and expiresUtc lt '1970-01-01T00:00:01.000Z'");
      yield { partitionKey: "otp", rowKey: "old", etag: "v1" };
      yield { partitionKey: "otp", rowKey: "renewed", etag: "v1" };
    },
    async deleteEntity(p, r, options) {
      assert.equal(options.etag, "v1");
      if (r === "renewed") throw Object.assign(new Error("Changed"), { statusCode: 412 });
      deleted.push(r);
    }
  });
  await store.purge(1000);
  assert.deepEqual(deleted, ["old"]);
});

test("customer SMTP requires verified TLS and treats recipient rejection as a failure", async () => {
  let configuration, message;
  const send = createMailer({ SMTP_HOST: "smtp.private.example", SMTP_FROM: "sender@example.com" }, config => {
    configuration = config;
    return { async sendMail(mail) { message = mail; return { accepted: mail.to, rejected: [] }; } };
  });
  await send(["user@example.com"], "Code", "Do not log this code.");
  assert.equal(configuration.port, 587);
  assert.equal(configuration.requireTLS, true);
  assert.equal(configuration.tls.rejectUnauthorized, true);
  assert.equal(message.from, "sender@example.com");
  assert.equal(configuration.auth, undefined);
  assert.throws(() => createMailer({ SMTP_HOST: "relay", SMTP_FROM: "s@example.com", SMTP_USER: "user" }), /both/);
  const rejected = createMailer({ SMTP_HOST: "relay", SMTP_FROM: "s@example.com", SMTP_PORT: "465" }, config => {
    assert.equal(config.secure, true);
    return { async sendMail() { return { accepted: [], rejected: ["u@example.com"] }; } };
  });
  await assert.rejects(() => rejected(["u@example.com"], "Subject", "Message"), /accept/);
});
