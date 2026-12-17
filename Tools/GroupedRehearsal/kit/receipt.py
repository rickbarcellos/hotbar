"""Inspect an independently authenticated handoff in memory. No decryption, extraction or app launch."""

import base64
import io
import json
import plistlib
import re
import stat
import zipfile

from audit import HEAD, TREE, HELPERS, PACKAGE, TOOL, sha, check

FILES = {"Hotbar-19.zip","Hotbar.zip","Hotbar.sig","appcast.xml","test-public.txt"}
VERSIONS = ["app.hotbar.Hotbar","0.1.0","19","20","arm64","26.0"]
ROUTE = ["HOTBAR_UPDATE_REHEARSAL","http://127.0.0.1:41738/appcast.xml","http://127.0.0.1:41738/Hotbar.zip"]
SCOPE = {"candidate":HEAD, "mode":ROUTE[0], "builds":["19","20"]}

def canonical(obj):
    return json.dumps(obj, sort_keys=True, separators=(",",":")).encode()

def members(raw, names):
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        check(len(z.infolist()) == len(names) and set(z.namelist()) == names, "member set")
        for entry in z.infolist():
            kind = stat.S_IFMT(entry.external_attr >> 16)
            check(kind in (0,stat.S_IFREG) and not entry.is_dir() and not entry.flag_bits & 1, "member type")
            check(entry.compress_type == zipfile.ZIP_STORED and 0 < entry.file_size <= len(raw), "stored bytes")
        return {n:z.read(n) for n in names}

def ciphertext(download, archive_sha, cms_sha):
    check(sha(download) == archive_sha, "Actions ZIP digest")
    result = members(download, {"Pair.cms"})["Pair.cms"]
    check(sha(result) == cms_sha, "protected run ciphertext digest")
    return result

def archive_identity(raw, version, public):
    with zipfile.ZipFile(io.BytesIO(raw)) as app:
        names=app.namelist()
        path="Hotbar.app/Contents/Info.plist"
        check(len(names)==len(set(names)) and path in names, "missing or ambiguous app identity")
        info=app.getinfo(path)
        check(stat.S_IFMT(info.external_attr >> 16) in (0,stat.S_IFREG) and 0 < info.file_size <= 1_048_576,"unexpected plist")
        values=plistlib.loads(app.read(path))
        required = {
            "CFBundleIdentifier":VERSIONS[0],"CFBundleShortVersionString":VERSIONS[1],
            "CFBundleVersion":version,"LSMinimumSystemVersion":VERSIONS[5],"HotbarUpdateRehearsal":True,
            "CFBundlePackageType":"APPL","CFBundleExecutable":"Hotbar","CFBundleDevelopmentRegion":"en","CFBundleIconName":"AppIcon",
            "SUFeedURL":ROUTE[1],"SUPublicEDKey":base64.b64encode(public).decode(),
            "SURequireSignedFeed":True,"SURequireFeedBundleIdentifier":True,"SUVerifyUpdateBeforeExtraction":True,
            "SUAllowsKeyRotationBeforeExtraction":False,"SUAllowsPackageUpdates":False,
            "SUEnableAutomaticChecks":False,"SUAllowsAutomaticUpdates":False,"SUAutomaticallyUpdate":False,
            "SUEnableSystemProfiling":False,"SUSendProfileInfo":False,"SUEnableJavaScript":False,
            "NSAppTransportSecurity":{"NSExceptionDomains":{"127.0.0.1":{"NSExceptionAllowsInsecureHTTPLoads":True}}},
        }
        for name, expected in required.items():
            check(canonical(values.get(name))==canonical(expected), "wrong packaged "+name)
        check(not any(k.startswith(("SU","_SU","HotbarUpdate","NSAppTransportSecurity")) and k not in required
                      for k in values), "unexpected updater or transport policy")

def inspect(plain, handoff_sha, run, head, commitment):
    check(sha(plain) == handoff_sha, "protected run plaintext digest")
    check(re.fullmatch("[1-9][0-9]*",run) and re.fullmatch("[a-f0-9]{40}",head), "trusted run and child")
    check(re.fullmatch("[a-f0-9]{64}",commitment), "trusted input commitment")
    payload = members(plain, FILES | {"receipt.json"})
    raw = payload.pop("receipt.json")
    record = json.loads(raw)
    check(canonical(record) == raw, "noncanonical or duplicate receipt keys")
    trust = record["trust"]
    pins = {"team","leaf","key","delivery"}
    check(set(trust) == pins | set(SCOPE) and all(re.fullmatch("[a-f0-9]{64}",trust[k]) for k in pins), "trust")
    check(all(trust[k] == value for k,value in SCOPE.items()), "wrong source, mode or pair")
    check(sha(canonical(trust)) == commitment, "not independently approved inputs")
    encoded = payload["test-public.txt"].strip()
    public = base64.b64decode(encoded,validate=True)
    check(len(public)==32 and any(public) and base64.b64encode(public)==encoded and sha(public)==trust["key"], "test identity")
    evidence = record["accepted"]
    check(type(evidence) is list and len(evidence)==2 and len(set(evidence))==2
          and all(re.fullmatch("[a-f0-9]{64}",x) for x in evidence), "acceptance record hashes")
    expected = {
        "GITHUB_SHA":head, "GITHUB_RUN_ID":run, "GITHUB_RUN_ATTEMPT":"1", "CANDIDATE":HEAD, "TREE":TREE,
        "INPUT_SHA256":commitment, "PACKAGE_SHA256":PACKAGE, "CLI_SHA256":TOOL,
        "helpers":HELPERS, "trust":trust, "versions":VERSIONS, "route":ROUTE, "accepted":evidence,
        "files":{n:[len(b),sha(b)] for n,b in payload.items()},
    }
    check(canonical(expected) == raw, "receipt pins or file integrity")
    check(payload["Hotbar-19.zip"] != payload["Hotbar.zip"], "identical app archives")
    archive_identity(payload["Hotbar-19.zip"],"19",public)
    archive_identity(payload["Hotbar.zip"],"20",public)
    return record
