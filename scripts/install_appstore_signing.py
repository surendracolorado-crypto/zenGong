#!/usr/bin/env python3
"""Install App Store profiles for Zen Gong CI export."""

from __future__ import annotations

import base64
import json
import os
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

BUNDLE_IDS = (
    "com.chauhan.zengong",
    "com.chauhan.zengong.ZenGongWidgetExtension",
    "com.chauhan.zengong.watchkitapp",
)
PROFILE_PREFIX = "ZenGong AppStore"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def der_to_jose(signature: bytes) -> bytes:
    if len(signature) < 8 or signature[0] != 0x30:
        raise ValueError("invalid ECDSA signature")
    index = 2
    if signature[1] & 0x80:
        index += signature[1] & 0x7F
    if signature[index] != 0x02:
        raise ValueError("invalid ECDSA R marker")
    r_len = signature[index + 1]
    r = signature[index + 2 : index + 2 + r_len]
    index = index + 2 + r_len
    if signature[index] != 0x02:
        raise ValueError("invalid ECDSA S marker")
    s_len = signature[index + 1]
    s = signature[index + 2 : index + 2 + s_len]
    return r.lstrip(b"\x00").rjust(32, b"\x00") + s.lstrip(b"\x00").rjust(32, b"\x00")


def make_token(key_id: str, issuer_id: str, key_path: Path) -> str:
    now = int(time.time())
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}, separators=(",", ":")).encode())
    payload = b64url(
        json.dumps(
            {"iss": issuer_id, "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
            separators=(",", ":"),
        ).encode()
    )
    signing_input = f"{header}.{payload}".encode()
    der = subprocess.check_output(
        ["openssl", "dgst", "-sha256", "-sign", str(key_path)],
        input=signing_input,
    )
    return f"{header}.{payload}.{b64url(der_to_jose(der))}"


class AscClient:
    def __init__(self, token: str) -> None:
        self.token = token

    def request(self, method: str, path: str, payload: dict | None = None) -> dict:
        data = None if payload is None else json.dumps(payload).encode("utf-8")
        req = urllib.request.Request(
            "https://api.appstoreconnect.apple.com" + path,
            data=data,
            headers={
                "Authorization": f"Bearer {self.token}",
                "Accept": "application/json",
                "Content-Type": "application/json",
            },
            method=method,
        )
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as exc:
            detail = exc.read().decode("utf-8", errors="replace")
            raise SystemExit(f"App Store Connect {method} {path} failed: {exc.code} {detail}") from exc


def find_bundle_id(client: AscClient, identifier: str) -> str:
    query = urllib.parse.urlencode({"filter[identifier]": identifier, "limit": "50"})
    body = client.request("GET", f"/v1/bundleIds?{query}")
    for item in body.get("data", []):
        if item.get("attributes", {}).get("identifier") == identifier:
            return item["id"]
    raise SystemExit(f"Bundle ID not registered: {identifier}")


def find_distribution_certificate_id(client: AscClient, serial: str) -> str:
    body = client.request("GET", "/v1/certificates?limit=200")
    serial = serial.replace(":", "").upper()
    for item in body.get("data", []):
        attrs = item.get("attributes", {})
        if attrs.get("certificateType") not in {"DISTRIBUTION", "IOS_DISTRIBUTION"}:
            continue
        item_serial = str(attrs.get("serialNumber", "")).replace(":", "").upper()
        if item_serial == serial:
            return item["id"]
    raise SystemExit(f"Distribution certificate serial {serial} was not found in App Store Connect")


def profile_certificate_ids(client: AscClient, profile_id: str) -> set[str]:
    body = client.request("GET", f"/v1/profiles/{profile_id}/certificates")
    return {item["id"] for item in body.get("data", [])}


def find_existing_profile(client: AscClient, bundle_resource_id: str, certificate_id: str) -> dict | None:
    query = urllib.parse.urlencode(
        {
            "filter[profileType]": "IOS_APP_STORE",
            "filter[profileState]": "ACTIVE",
            "include": "bundleId,certificates",
            "limit": "200",
        }
    )
    body = client.request("GET", f"/v1/profiles?{query}")
    for item in body.get("data", []):
        relationships = item.get("relationships", {})
        related_bundle = relationships.get("bundleId", {}).get("data") or {}
        related_certs = {cert["id"] for cert in relationships.get("certificates", {}).get("data", [])}
        if related_bundle.get("id") != bundle_resource_id:
            continue
        if certificate_id in related_certs or certificate_id in profile_certificate_ids(client, item["id"]):
            return item
    return None


def create_profile(client: AscClient, identifier: str, bundle_resource_id: str, certificate_id: str) -> dict:
    name = f"{PROFILE_PREFIX} {identifier}"
    body = client.request(
        "POST",
        "/v1/profiles",
        {
            "data": {
                "type": "profiles",
                "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": bundle_resource_id}},
                    "certificates": {"data": [{"type": "certificates", "id": certificate_id}]},
                },
            }
        },
    )
    return body["data"]


def download_profile(client: AscClient, profile: dict) -> tuple[str, str, bytes]:
    profile_id = profile["id"]
    attrs = profile.get("attributes", {})
    content = attrs.get("profileContent")
    uuid = attrs.get("uuid")
    name = attrs.get("name")
    if not content or not uuid or not name:
        body = client.request("GET", f"/v1/profiles/{profile_id}")
        attrs = body["data"]["attributes"]
        content = attrs.get("profileContent")
        uuid = attrs.get("uuid")
        name = attrs.get("name")
    if not content or not uuid or not name:
        raise SystemExit(f"Profile {profile_id} is missing content, uuid, or name")
    return name, uuid, base64.b64decode(content)


def write_export_options(path: Path, team_id: str, profile_names: dict[str, str]) -> None:
    lines = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
        '<plist version="1.0">',
        "<dict>",
        "    <key>method</key>",
        "    <string>app-store-connect</string>",
        "    <key>destination</key>",
        "    <string>upload</string>",
        "    <key>signingStyle</key>",
        "    <string>manual</string>",
        "    <key>signingCertificate</key>",
        "    <string>Apple Distribution</string>",
        "    <key>teamID</key>",
        f"    <string>{team_id}</string>",
        "    <key>manageAppVersionAndBuildNumber</key>",
        "    <true/>",
        "    <key>uploadSymbols</key>",
        "    <true/>",
        "    <key>provisioningProfiles</key>",
        "    <dict>",
    ]
    for bundle_id, profile_name in profile_names.items():
        lines.append(f"        <key>{bundle_id}</key>")
        lines.append(f"        <string>{profile_name}</string>")
    lines.extend(["    </dict>", "</dict>", "</plist>", ""])
    path.write_text("\n".join(lines), encoding="utf-8")


def main() -> None:
    key_id = os.environ["ASC_KEY_ID"]
    issuer_id = os.environ["ASC_ISSUER_ID"]
    key_path = Path(os.environ["ASC_KEY_PATH"])
    team_id = os.environ["APPLE_TEAM_ID"]
    serial = os.environ["DIST_CERT_SERIAL"]
    export_options = Path(os.environ.get("EXPORT_OPTIONS_PLIST", "ExportOptions.plist"))

    client = AscClient(make_token(key_id, issuer_id, key_path))
    certificate_id = find_distribution_certificate_id(client, serial)

    profile_dirs = [
        Path.home() / "Library/MobileDevice/Provisioning Profiles",
        Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles",
    ]
    for directory in profile_dirs:
        directory.mkdir(parents=True, exist_ok=True)

    profile_names: dict[str, str] = {}
    for identifier in BUNDLE_IDS:
        bundle_resource_id = find_bundle_id(client, identifier)
        profile = find_existing_profile(client, bundle_resource_id, certificate_id)
        if profile is None:
            print(f"Creating App Store profile for {identifier}")
            profile = create_profile(client, identifier, bundle_resource_id, certificate_id)
        else:
            print(f"Reusing App Store profile for {identifier}")
        name, uuid, content = download_profile(client, profile)
        for directory in profile_dirs:
            (directory / f"{uuid}.mobileprovision").write_bytes(content)
        profile_names[identifier] = name
        print(f"Installed profile {name} ({uuid})")

    write_export_options(export_options, team_id, profile_names)
    print(f"Wrote {export_options}")


if __name__ == "__main__":
    main()
