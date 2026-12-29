#!/usr/bin/env python3
"""Make a personal copy of the unsigned IPA that already knows its server.

    python3 perso.py Argos.ipa Argos-perso.ipa HOST TOKEN [PORT]

The copy holds the token: keep it private. AltStore signs it when installing.
"""
import json, sys, uuid, zipfile

source, target, host, token = sys.argv[1:5]
port = int(sys.argv[5]) if len(sys.argv) > 5 else 18790
with zipfile.ZipFile(source) as old, zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as new:
    apps = {n.split("/")[1] for n in old.namelist() if n.startswith("Payload/") and ".app/" in n}
    assert len(apps) == 1, f"expected one app in the IPA, found {apps}"
    added = f"Payload/{apps.pop()}/perso.json"
    # Entries are copied as they are, so file permissions survive.
    for entry in old.infolist():
        if entry.filename != added:
            new.writestr(entry, old.read(entry))
    new.writestr(added, json.dumps({"stamp": uuid.uuid4().hex, "host": host, "port": port, "token": token}))
