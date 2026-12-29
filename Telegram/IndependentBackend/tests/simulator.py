#!/usr/bin/env python3
"""Build a fresh offline iPhone Simulator copy. No test hooks in the shipping target."""
from pathlib import Path
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

SRC = Path(__file__).resolve().parents[1]
ROOT = SRC.parents[1]
IDENTIFIER = "org.independentchat.ios.offline"
PROJECT = Path("Telegram/Telegram-iOS/Telegram.xcodeproj")
SCENES = {"login": "", "chats": "chats", "direct": "0", "group": "1",
          "subscriber": "2", "owner": "3"}


def stage(tmp):
    """Copy only checked-in inputs. Never use a deployment file from the working tree."""
    permitted = set((SRC / "sparse-checkout.txt").read_text().splitlines())
    for path in permitted:
        if path.endswith("/") or path in {"/README.md", "/.gitignore"}:
            continue
        if not path.startswith(("/Telegram/", "/submodules/")) or ".." in Path(path).parts:
            raise ValueError("Invalid source path")
        dest = tmp / path[1:]
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / path[1:], dest)
    app = tmp / "Telegram/IndependentBackend"
    web = app / "web"
    web.mkdir(parents=True)
    for name in ("Vault.swift", "PinnedTransport.swift", "IndependentAccount.swift",
                 "IndependentBackend.swift", "ChatMessageBubbleItem.swift", "DaySeparatorView.swift",
                 "COPYING", "ORIGINS.md", "Info.plist"):
        shutil.copyfile(SRC / name, app / name)
    for name in ("index.html", "keys.js", "direct.js", "sodium.js", "WRAPPERS-LICENSE.txt",
                 "SODIUM-LICENSE.txt"):
        shutil.copyfile(SRC / "web" / name, web / name)
    shutil.copyfile(SRC / "tests/offline-engine.js", web / "engine.js")
    (web / "deployment.json").write_text(json.dumps(dict(host="fixture.invalid", port=1, certificate="offline")))
    for name in ("project.pbxproj", "xcshareddata/xcschemes/Telegram.xcscheme"):
        original = ROOT / PROJECT / name
        copy = tmp / PROJECT / name
        copy.parent.mkdir(parents=True, exist_ok=True)
        contents = original.read_text().replace("org.independentchat.ios", IDENTIFIER)
        copy.write_text(contents.replace('"iphoneos iphonesimulator"', '"iphonesimulator"'))
    entry = tmp / "Telegram/Telegram-iOS/main.m"
    entry.write_text('#import <TargetConditionals.h>\n#if !TARGET_OS_SIMULATOR\n'
                     '#error "Offline fixture is Simulator only"\n#endif\n' + entry.read_text())
    source = app / "IndependentBackend.swift"
    hook = "            session.ready = true"
    contents = source.read_text()
    if contents.count(hook) != 1:
        raise RuntimeError("Unexpected backend source")
    body = '''
            #if !DEBUG || !targetEnvironment(simulator)
            #error("Debug simulator fixture only")
            #endif
            let scene = ProcessInfo.processInfo.environment["IOS_FIXTURE_PREVIEW"] ?? ""
            if !scene.isEmpty {
                Task { @MainActor in
                    try await self.session.authenticate("login", [:])
                    try await Task.sleep(nanoseconds: 400_000_000)
                    if let id = Int(scene), let room = self.session.rooms.first(where: { $0.id == id }),
                       let root = self.host?.window?.rootViewController as? TelegramRootController {
                        root.openChat(room)
                    }
                }
            }
'''
    source.write_text(contents.replace(hook, hook + body))
    return tmp / PROJECT


def run(*command, **options):
    subprocess.run([str(arg) for arg in command], check=True, **options)


def smoke(tmp):
    phone = os.environ.get("CHAT_SIM_DEVICE", "com.apple.CoreSimulator.SimDeviceType.iPhone-15-Pro")
    sim = ["xcrun", "simctl"]
    device = subprocess.check_output(sim + ["create", "Independent Chat " + tmp.name, phone],
                                     text=True).strip()
    if not re.fullmatch("[0-9a-fA-F-]{36}", device):
        raise RuntimeError("Could not create temporary simulator")
    try:
        derived = tmp / "DerivedData"
        run("xcodebuild", "-project", tmp / PROJECT, "-scheme", "Telegram", "-configuration", "Debug",
            "-destination", "platform=iOS Simulator,id=" + device, "-derivedDataPath", derived, "build")
        app = derived / "Build/Products/Debug-iphonesimulator/Telegram.app"
        run(*sim, "bootstatus", device, "-b")
        run(*sim, "install", device, app)
        for label, room in SCENES.items():
            run(*sim, "launch", "--terminate-running-process", device, IDENTIFIER,
                env=dict(os.environ, SIMCTL_CHILD_IOS_FIXTURE_PREVIEW=room))
            time.sleep(5)
            run(*sim, "io", device, "screenshot", tmp / (label + ".png"))
        print("Inspect the six UI screenshots at", tmp)
    finally:
        subprocess.run(sim + ["shutdown", device], check=False)
        run(*sim, "delete", device)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--smoke", action="store_true", help="Build and capture six disposable Simulator views")
    args = cli.parse_args()
    if args.smoke and sys.platform != "darwin":
        raise SystemExit("Xcode and Simulator are required for --smoke.")
    directory = Path(tempfile.mkdtemp(prefix="IndependentChatUI-"))
    print("Disposable offline project:", stage(directory), flush=True)
    if args.smoke:
        smoke(directory)
