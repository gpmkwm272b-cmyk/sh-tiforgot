#!/usr/bin/env python3
"""Creates a throwaway distribution certificate and App Store profiles via the
App Store Connect API, and removes them again with `cleanup`."""
import json, os, sys, time, urllib.request, urllib.error
import jwt  # PyJWT

API = "https://api.appstoreconnect.apple.com/v1"
STATE = os.path.join(os.environ["RUNNER_TEMP"], "signing-state.json")


def token():
    key = open(os.environ["ASC_KEY_PATH"]).read()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
                      key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def call(method, path, body=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            data = r.read()
            return json.loads(data) if data else {}
    except urllib.error.HTTPError as e:
        print(f"{method} {path} -> {e.code}: {e.read().decode()}", file=sys.stderr)
        raise


def ensure_capability(bundle_id, capability):
    """Turns on a capability (such as HealthKit) for an App ID, so new profiles carry it."""
    have = call("GET", f"/bundleIds/{bundle_id}/bundleIdCapabilities")["data"]
    if any(c["attributes"]["capabilityType"] == capability for c in have):
        return
    call("POST", "/bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities",
        "attributes": {"capabilityType": capability},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_id}}}}})
    print(f"Yetki açıldı: {capability}")


def setup(csr_path, base):
    csr = open(csr_path).read()
    csr = "".join(l for l in csr.splitlines() if "-----" not in l)
    cert = call("POST", "/certificates", {"data": {"type": "certificates", "attributes": {
        "certificateType": "DISTRIBUTION", "csrContent": csr}}})["data"]
    state = {"cert": cert["id"], "profiles": {}}
    json.dump(state, open(STATE, "w"))
    open(os.path.join(os.environ["RUNNER_TEMP"], "dist.cer"), "wb").write(
        __import__("base64").b64decode(cert["attributes"]["certificateContent"]))
    profdir = os.path.expanduser("~/Library/MobileDevice/Provisioning Profiles")
    os.makedirs(profdir, exist_ok=True)
    mapping = {}
    for ident in [base, base + ".widgets", base + ".share"]:
        found = call("GET", f"/bundleIds?filter[identifier]={ident}&limit=200")["data"]
        bid = next(b["id"] for b in found if b["attributes"]["identifier"] == ident)
        if ident == base:
            ensure_capability(bid, "HEALTHKIT")
        name = f"ci {ident} {int(time.time())}"
        prof = call("POST", "/profiles", {"data": {"type": "profiles", "attributes": {
            "name": name, "profileType": "IOS_APP_STORE"}, "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bid}},
            "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}}})["data"]
        state["profiles"][ident] = prof["id"]
        json.dump(state, open(STATE, "w"))
        uuid = prof["attributes"]["uuid"]
        open(os.path.join(profdir, uuid + ".mobileprovision"), "wb").write(
            __import__("base64").b64decode(prof["attributes"]["profileContent"]))
        mapping[ident] = uuid
        print(f"Profil hazır: {ident}")
    json.dump(mapping, open(os.path.join(os.environ["RUNNER_TEMP"], "profiles.json"), "w"))


def cleanup():
    if not os.path.exists(STATE):
        return
    state = json.load(open(STATE))
    for pid in state["profiles"].values():
        try: call("DELETE", f"/profiles/{pid}")
        except Exception: pass
    try: call("DELETE", f"/certificates/{state['cert']}")
    except Exception: pass
    print("Geçici sertifika ve profiller silindi.")


def share(app, version):
    """Hands a processed build to the external testers and asks for beta review."""
    try:
        build = None
        for _ in range(20):
            found = call("GET", f"/builds?filter[app]={app}&filter[version]={version}")["data"]
            if found:
                build = found[0]["id"]
                break
            time.sleep(15)
        if not build:
            print("::warning::Sürüm bulunamadı, dış testerlara eklenmedi.")
            return
        groups = call("GET", f"/apps/{app}/betaGroups")["data"]
        for group in groups:
            if not group["attributes"].get("isInternalGroup"):
                call("POST", f"/betaGroups/{group['id']}/relationships/builds",
                     {"data": [{"type": "builds", "id": build}]})
                print(f"Dış test grubuna eklendi: {group['attributes']['name']}")
        call("POST", "/betaAppReviewSubmissions",
             {"data": {"type": "betaAppReviewSubmissions", "relationships": {"build": {"data": {"type": "builds", "id": build}}}}})
        print("Beta incelemesine gönderildi.")
    except Exception as error:
        print(f"::warning::Dış testerlara paylaşılamadı: {error}")


def wait(base, version):
    """Waits until Apple finishes checking the upload; fails the job if Apple rejects it."""
    apps = call("GET", f"/apps?filter[bundleId]={base}")["data"]
    app = next(a["id"] for a in apps if a["attributes"]["bundleId"] == base)
    deadline = time.time() + 30 * 60
    while time.time() < deadline:
        uploads = call("GET", f"/apps/{app}/buildUploads?limit=20&sort=-uploadedDate")["data"]
        mine = [u for u in uploads if u["attributes"]["cfBundleVersion"] == version]
        if mine:
            state = mine[0]["attributes"]["state"]
            if state["state"] == "FAILED":
                for error in state.get("errors", []):
                    print(f"::error::Apple sürümü reddetti ({error.get('code')}): {error.get('description')}")
                sys.exit(1)
            if state["state"] == "COMPLETE":
                print(f"Apple sürüm {version} için işlemeyi bitirdi.")
                share(app, version)
                return
            print(f"Apple işliyor: {state['state']}")
        time.sleep(30)
    print("::warning::Apple'ın işlemesi 30 dakikada bitmedi; TestFlight'tan kontrol et.")


if __name__ == "__main__":
    if sys.argv[1] == "setup":
        setup(sys.argv[2], sys.argv[3])
    elif sys.argv[1] == "wait":
        wait(sys.argv[2], sys.argv[3])
    elif sys.argv[1] == "next":
        # Prints the next free build number (one above the highest uploaded so far).
        base = sys.argv[2]
        apps = call("GET", f"/apps?filter[bundleId]={base}")["data"]
        app = next(a["id"] for a in apps if a["attributes"]["bundleId"] == base)
        builds = call("GET", f"/builds?filter[app]={app}&sort=-uploadedDate&limit=50&fields[builds]=version")["data"]
        uploads = call("GET", f"/apps/{app}/buildUploads?limit=50&sort=-uploadedDate")["data"]
        numbers = [int(b["attributes"]["version"]) for b in builds if b["attributes"]["version"].isdigit()]
        numbers += [int(u["attributes"]["cfBundleVersion"]) for u in uploads if str(u["attributes"].get("cfBundleVersion", "")).isdigit()]
        print(max(numbers or [100]) + 1)
    else:
        cleanup()
