#!/usr/bin/env python3
import datetime
import json
import os
import sys

home = sys.argv[1]
ssh = os.path.join(home, ".ssh")
confd = os.path.join(ssh, "config.d")
config = os.path.join(home, ".config", "jump")
support = os.path.join(home, "Library", "Application Support", "Jump")
for path in (confd, os.path.join(config, "icons"), support):
    os.makedirs(path, exist_ok=True)

with open(os.path.join(ssh, "config"), "w") as f:
    f.write("Include ~/.ssh/config.d/*.conf\n\nHost *\n  AddKeysToAgent yes\n\nHost shipyard-legacy\n  HostName 203.0.113.40\n  User root\n")
for key in ("id_ed25519", "id_rsa"):
    with open(os.path.join(ssh, key), "w") as f:
        f.write("not a real key\n")
with open(os.path.join(ssh, "id_ed25519.pub"), "w") as f:
    f.write("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeFakeFakeFakeFakeFakeFakeFakeFakeFakeFa qa@jump\n")

rows = [
    ("nw", "Northwind Rental", "Gateway", "test", "nw-gateway-test", "gw.test.northwind.example", "deploy", None, "A1000001"),
    ("nw", "Northwind Rental", "Gateway", "acc", "nw-gateway-acc", "gw.acc.northwind.example", "deploy", None, "A1000002"),
    ("nw", "Northwind Rental", "Gateway", "prod", "nw-gateway-prod", "gw.northwind.example", "deploy", None, "A1000003"),
    ("nw", "Northwind Rental", "Web", "acc", "nw-web-acc", "10.20.0.21", "www", "nw-gateway-acc", "A1000004"),
    ("nw", "Northwind Rental", "Web", "prod", "nw-web-prod", "10.20.8.21", "www", "nw-gateway-prod", "A1000005"),
    ("nw", "Northwind Rental", "Database", "prod", "nw-database-prod", "10.20.8.30", "deploy", "nw-gateway-prod", "A1000006"),
    ("nw", "Northwind Rental", "Worker", "acc", "nw-worker-acc", "10.20.0.40", "deploy", "nw-gateway-acc", "A1000007"),
    ("fe", "Fjord Energy", "Hub", "acc", "fe-hub-acc", "192.0.2.12", "fjord", None, "A1000008"),
    ("fe", "Fjord Energy", "Hub", "prod", "fe-hub-prod", "192.0.2.10", "fjord", None, "A1000009"),
    ("fe", "Fjord Energy", "API", "prod", "fe-api-prod", "192.0.2.20", "deploy", "fe-hub-prod", "A1000010"),
    ("bs", "Bluebird Studio", "Web", "test", "bs-web-test", "web.test.bluebird.example", "www", None, "A1000011"),
    ("bs", "Bluebird Studio", "Web", "prod", "bs-web-prod", "web.bluebird.example", "www", None, "A1000012"),
    ("ops", "Internal Tools", "Bastion", "prod", "ops-bastion-prod", "198.51.100.5", "admin", None, "A1000013"),
    ("ops", "Internal Tools", "CI", "prod", "ops-ci-prod", "10.99.1.5", "runner", "ops-bastion-prod", "A1000014"),
]
lines = ["# Managed by Jump. Hand edits are detected and kept.", ""]
for code, client, role, env, alias, host, user, proxy, ident in rows:
    tags = ",".join([code, role.lower(), env])
    lines.append(f'# jump: id={ident} app={code} client="{client}" env={env} role={role} tags={tags} description="{role} connection for {client} [{env}]"')
    lines += [f"Host {alias}", f"  HostName {host}", f"  User {user}", "  Port 22", "  IdentityFile ~/.ssh/id_ed25519"]
    if proxy:
        lines.append(f"  ProxyJump {proxy}")
    if alias == "nw-gateway-acc":
        lines += ["  ForwardAgent yes", "  ServerAliveInterval 30"]
    lines.append("")
with open(os.path.join(confd, "jump.conf"), "w") as f:
    f.write("\n".join(lines))
os.chmod(os.path.join(ssh, "config"), 0o600)
os.chmod(os.path.join(confd, "jump.conf"), 0o600)

catalog = {
    "schemaVersion": 1,
    "clients": [
        {"id": "northwind-rental", "name": "Northwind Rental", "code": "nw", "aliases": ["northwind"], "type": "Client",
         "description": "Rental platform — web, API and workers.", "icon": "icons/northwind-rental.png"},
        {"id": "fjord-energy", "name": "Fjord Energy", "code": "fe", "aliases": ["fjord"], "type": "Client", "icon": "icons/fjord-energy.png"},
        {"id": "bluebird-studio", "name": "Bluebird Studio", "code": "bs", "aliases": ["bluebird"], "type": "Client"},
        {"id": "internal-tools", "name": "Internal Tools", "code": "ops", "aliases": ["internal"], "type": "Internal project"},
    ],
    "environments": [
        {"id": "test", "name": "Test", "code": "test", "aliases": ["testing"], "hue": 185},
        {"id": "acc", "name": "Acceptance", "code": "acc", "aliases": ["acceptance", "accept"], "hue": 65},
        {"id": "prod", "name": "Production", "code": "prod", "aliases": ["production", "live"], "hue": 25},
    ],
    "tags": [
        {"id": "gateway", "name": "gateway", "aliases": ["gw", "gate"], "description": "Entry point into a private network"},
        {"id": "web", "name": "web", "aliases": ["www"], "description": "Serves HTTP traffic"},
        {"id": "database", "name": "database", "aliases": ["db"]},
        {"id": "worker", "name": "worker", "aliases": ["queue"]},
        {"id": "hub", "name": "hub"},
        {"id": "api", "name": "api"},
        {"id": "bastion", "name": "bastion", "aliases": ["jump"]},
        {"id": "ci", "name": "ci", "aliases": ["runner"]},
    ],
}
with open(os.path.join(config, "catalog.json"), "w") as f:
    json.dump(catalog, f, indent=2)

now = datetime.datetime.now(datetime.timezone.utc)
recent = [("A1000002", "nw-gateway-acc", 3, 12), ("A1000009", "fe-hub-prod", 45, 4), ("A1000005", "nw-web-prod", 120, 7),
          ("A1000003", "nw-gateway-prod", 300, 18), ("A1000013", "ops-bastion-prod", 1200, 2), ("A1000012", "bs-web-prod", 1800, 1),
          ("A1000004", "nw-web-acc", 3000, 3), ("A1000010", "fe-api-prod", 4200, 1), ("A1000006", "nw-database-prod", 4320, 2)]
history = [{"connectionID": i, "hostAlias": a, "connectedAt": (now - datetime.timedelta(minutes=m)).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "source": "app", "count": c} for i, a, m, c in recent]
with open(os.path.join(support, "history.json"), "w") as f:
    json.dump(history, f, indent=2)
with open(os.path.join(support, "favorites.json"), "w") as f:
    json.dump({"connections": ["A1000002", "A1000009"], "pinnedClients": ["northwind-rental"], "legacyHistoryMerged": True}, f)
