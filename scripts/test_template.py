"""Regression checks for the customer deployment's Linux/public-endpoint contract."""

import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


def resources(template):
    for resource in template.get("resources", []):
        yield resource
        if resource["type"] == "Microsoft.Resources/deployments":
            yield from resources(resource["properties"]["template"])


class CustomerTemplateTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.template = json.loads((ROOT / "azuredeploy.json").read_text(encoding="utf-8-sig"))
        cls.resources = list(resources(cls.template))

    def one(self, resource_type):
        matches = [r for r in self.resources if r["type"] == resource_type]
        self.assertEqual(len(matches), 1, resource_type)
        return matches[0]

    def test_no_network_resources_or_network_inputs(self):
        self.assertFalse([r["type"] for r in self.resources if r["type"].startswith("Microsoft.Network/")])
        for template in [self.template] + [
            r["properties"]["template"] for r in self.resources
            if r["type"] == "Microsoft.Resources/deployments"
        ]:
            for name in template.get("parameters", {}):
                self.assertFalse(any(term in name.lower() for term in ("cidr", "subnet", "vnet")), name)
        site = self.one("Microsoft.Web/sites")
        self.assertNotIn("virtualNetworkSubnetId", site["properties"])
        self.assertNotIn("vnetRouteAllEnabled", site["properties"])

    def test_public_network_does_not_enable_anonymous_or_key_access(self):
        storage = self.one("Microsoft.Storage/storageAccounts")["properties"]
        self.assertEqual(storage["publicNetworkAccess"], "Enabled")
        self.assertEqual(storage["networkAcls"]["defaultAction"], "Allow")
        self.assertEqual(storage["networkAcls"]["virtualNetworkRules"], [])
        self.assertIs(storage["allowBlobPublicAccess"], False)
        self.assertIs(storage["allowSharedKeyAccess"], False)
        self.assertIs(storage["supportsHttpsTrafficOnly"], True)
        containers = self.one("Microsoft.Storage/storageAccounts/blobServices/containers")
        self.assertEqual(containers["properties"]["publicAccess"], "None")
        self.assertEqual(self.one("Microsoft.Web/sites")["identity"]["type"], "SystemAssigned")
        roles = [r for r in self.resources if r["type"] == "Microsoft.Authorization/roleAssignments"]
        self.assertEqual(len(roles), 2)
        for role in roles:
            self.assertIn("identity.principalId", role["properties"]["principalId"])
        serialized = json.dumps(self.template).lower()
        self.assertNotIn("listkeys(", serialized)
        self.assertNotIn("accountkey=", serialized)

    def test_linux_runtime_and_startup_replace_windows_configuration(self):
        plan = self.one("Microsoft.Web/serverfarms")
        self.assertEqual(plan["kind"], "linux")
        self.assertIs(plan["properties"]["reserved"], True)
        site = self.one("Microsoft.Web/sites")
        self.assertIn("linux", site["kind"])
        config = site["properties"]["siteConfig"]
        self.assertEqual(config["linuxFxVersion"], "NODE|24-lts")
        self.assertEqual(config["appCommandLine"], "node server.js")
        self.assertIs(config["alwaysOn"], True)
        settings = next(r for r in self.resources
                        if r["type"] == "Microsoft.Web/sites/config" and r["name"].endswith("'appsettings')]"))
        self.assertNotIn("WEBSITE_NODE_DEFAULT_VERSION", settings["properties"])
        self.assertNotIn("WEBSITE_VNET_ROUTE_ALL", settings["properties"])


if __name__ == "__main__":
    unittest.main()
