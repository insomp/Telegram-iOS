#!/usr/bin/env python3
"""Builds the app for your own Sidelane server.

    sparkd key > network.json          (on the server)
    tools/spark/configure_network.py network.json --bundle-id com.example.sidelane [--team-id ABCDE12345]

Writes the server's address and key into submodules/MtProtoKit/Sources/MTSparkNetwork.m, puts the name and the web
address into the app's texts, and writes build-input/spark-configuration.json for Make.py.

Without network.json it writes only the last of these. The app then builds, but reaches no server.
"""
import argparse
import ipaddress
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
NETWORK = ROOT / "submodules/MtProtoKit/Sources/MTSparkNetwork.m"
CONFIGURATION = ROOT / "build-input/spark-configuration.json"
TEXTS = ["Telegram/BUILD", "Telegram/SiriIntents/IntentHandler.swift", "submodules/TelegramUI/Sources/StoreDownloadedMedia.swift",
         "submodules/WidgetItems/Sources/WidgetItems.swift"]


def value(name, source):
    return re.search(r"\)%s \{\n    return @?\"?([^;\"]*)" % name, source).group(1)


def put(name, literal, source):
    source, n = re.subn(r"(\)%s \{\n    return )[^\n]*(;\n)" % name, lambda m: m.group(1) + literal + m.group(2), source)
    if n != 1:
        sys.exit(f"cannot find where to put {name}")
    return source


def quoted(s):
    return "@" + json.dumps(s, ensure_ascii=True)


def rewrite_texts(old, new):
    """old and new: the app's name, domain and web address."""
    pairs = {a: b for a, b in ((old[2], new[2]), (old[1], new[1]), (old[0], new[0])) if a != b}
    if not pairs:
        return
    words = "|".join(re.escape(a) for a in sorted(pairs, key=len, reverse=True))
    find = re.compile(r"(?:(?<![\w.])|(?<=\\n))(?:%s)(?![\w])" % words)
    texts = [ROOT / p for p in TEXTS] + sorted(ROOT.glob("Telegram/Telegram-iOS/*.lproj/*.strings"))
    for path in texts:
        before = path.read_text(encoding="utf-8")
        # In one pass, so that a new value is never taken for an old one.
        if path.suffix == ".strings":
            # Only what stands behind the equals sign: the names of the texts stay.
            after = re.sub(r'(?<== ")(?:[^"\\]|\\.)*(?=";)', lambda m: re.sub(r"\\n|" + find.pattern, lambda w: pairs.get(w.group(0), w.group(0)), m.group(0)), before, flags=re.S)
        else:
            after = find.sub(lambda m: pairs[m.group(0)], before)
        if after != before:
            path.write_text(after, encoding="utf-8")


def read_network(file):
    try:
        c = json.loads(pathlib.Path(file).read_text())
    except FileNotFoundError:
        sys.exit(f"{file} is not here. Run `sparkd key` on the server and save what it prints as {file}.")
    except ValueError:
        sys.exit(f"{file} is not what `sparkd key` prints. It should begin with {{ and end with }}.")
    missing = [k for k in ("app_name", "domain", "web_url", "ip", "port", "public_key") if k not in c]
    if missing:
        sys.exit(f"{file} lacks {', '.join(missing)}.")
    return c


def set_network(file):
    c = read_network(file)
    ip = ipaddress.ip_address(c["ip"])
    port = int(c["port"])
    if not 0 < port < 65536:
        sys.exit("bad port")
    lines = c["public_key"].strip().splitlines()
    if len(lines) < 4 or lines[0] != "-----BEGIN RSA PUBLIC KEY-----" or lines[-1] != "-----END RSA PUBLIC KEY-----" \
            or not all(re.fullmatch(r"[A-Za-z0-9+/=]+", x) for x in lines[1:-1]):
        sys.exit("bad public key")
    if not re.fullmatch(r"https?://[A-Za-z0-9.\-:]+", c["web_url"]):
        sys.exit("bad web_url")
    if not re.fullmatch(r"[A-Za-z0-9.\-]+", c["domain"]):
        sys.exit("bad domain")
    if not re.fullmatch(r"\w[\w .\-]{0,29}", c["app_name"]):
        sys.exit("bad app_name: up to 30 letters, digits, spaces, dots and hyphens")

    source = NETWORK.read_text(encoding="utf-8")
    new = (c["app_name"], c["domain"], c["web_url"])
    rewrite_texts([value(name, source) for name in ("appName", "domain", "webUrl")], new)
    for name, literal in zip(("appName", "domain", "webUrl"), map(quoted, new)):
        source = put(name, literal, source)
    source = put("serverIp", quoted(str(ip)), source)
    source = put("serverPort", str(port), source)
    source = put("serverPublicKey", quoted("\n".join(lines)), source)
    NETWORK.write_text(source, encoding="utf-8")
    print(f"The app will use {ip} port {port}, and call itself a client of {c['domain']}.")


def main():
    args = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    args.add_argument("network", nargs="?", help="what `sparkd key` printed")
    args.add_argument("--bundle-id", required=True, help="your own identifier of the app, such as com.example.sidelane")
    args.add_argument("--team-id", default="", help="your Apple Developer team; needed for a device, not for the simulator")
    args = args.parse_args()

    if not re.fullmatch(r"[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)+", args.bundle_id) or args.bundle_id.startswith(("ph.telegra", "org.telegram")):
        sys.exit("bad bundle id: take one of your own, such as com.example.sidelane")
    if not re.fullmatch(r"([A-Z0-9]{10})?", args.team_id):
        sys.exit("bad team id: it has 10 capital letters and digits")

    if args.network:
        set_network(args.network)
    app_name = value("appName", NETWORK.read_text(encoding="utf-8"))

    CONFIGURATION.parent.mkdir(exist_ok=True)
    CONFIGURATION.write_text(json.dumps({
        "bundle_id": args.bundle_id,
        # Telegram's own servers ask for these two. This server does not.
        "api_id": "1",
        "api_hash": "0" * 32,
        "team_id": args.team_id or "0000000000",
        "is_internal_build": "false",
        "is_appstore_build": "true",
        "appstore_id": "0",
        "app_specific_url_scheme": re.sub(r"[^a-z0-9]", "", app_name.lower()) or "sidelane",
        "premium_iap_product_id": "",
        "enable_siri": False,
        "enable_icloud": False,
        # Notifications through Apple. Xcode makes it "production" when it signs for TestFlight or the App Store.
        "aps_environment": "development" if args.team_id else "",
    }, indent=2) + "\n")
    if not args.network:
        print("Ready to build. The server's address and key are unchanged.")


if __name__ == "__main__":
    main()
