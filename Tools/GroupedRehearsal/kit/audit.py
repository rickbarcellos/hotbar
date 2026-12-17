"""Managed 19-to-20 source and package pins."""

import hashlib

BASE = "306f2aa0ae21e612f7e218a14958ac79da7ff52e"
HEAD = "905b5b692d8643250505e87fc4e94a00e54e3376"
TREE = "25760524320eebf4ce44cef142909e8c8a45bb72"
BUNDLE = "879410bd25238f2d5644cab5454a05bc20ba4a5647ddc9db1adb9b3792d78e40"
PACKAGE = "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"
TOOL = "43c249771bafc3aa581228abae00731a012d324691b8292860896635050be76b"
HELPERS = {
    "rehearsal.py": "110f4091360e7e6772ab8e1577a7413bae27e32b4b0516b12f69768c70c69c35",
    "verify.swift": "9cdaf93c8b325846608188b9f6e1e370dadd64d11f5067f726a9156471b4e74c",
}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def check(ok, why):
    if not ok:
        raise ValueError(why)
