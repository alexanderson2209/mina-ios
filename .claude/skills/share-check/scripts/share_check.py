#!/usr/bin/env python3
"""Looks for things that must never leave this Mac: in the project's files, in all of git's history, and in a zip.

usage: share_check.py [file.zip ...]      exit code 1 if something was found

Prints where something was found, never the private value itself. Private words come from .env (UDID, TEAM, IDENTITY and,
if set, PRIVATE_WORDS="one,two"), plus this Mac's home folder and git's global email address.
"""
import hashlib, os, re, subprocess, sys, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
NEVER = re.compile(r"(^|/)(\.env|saveData[^/]*|[^/]*\.(yc|ipa|pkg|metallib|p12|cer|pem|key|mobileprovision|ips|log))$|\.(app|xcarchive)/", re.I)
SECRETS = {
    "a private key": rb"-----BEGIN [A-Z ]*PRIVATE KEY-----\s+[\w+/=]{40}",
    "a certificate": rb"-----BEGIN CERTIFICATE-----\s+[\w+/=]{40}",
    "a sign-in token": rb"\beyJ[\w-]{20,}\.[\w-]{20,}\.[\w-]{20,}",
    "a GitHub, AWS or Slack key": rb"\b(gh[pousr]_\w{30,}|github_pat_\w{30,}|AKIA[0-9A-Z]{16}|xox[abp]-[\w-]{10,})",
    "a written-out password": rb"(?i)\b(password|passwd|secret|refresh_token)[\"']?\s*[:=]\s*[\"'][^\"'\s$%@{<]{8,}[\"']",
}


def run(*cmd, data=None):
    return subprocess.run(cmd, cwd=ROOT, input=data, capture_output=True, check=True).stdout


def settings():
    keys = ("UDID", "TEAM", "IDENTITY", "GAME_APP", "PRIVATE_WORDS")
    script = '. scripts/lib.sh; load_env; PRIVATE_WORDS="$(. ./.env 2>/dev/null; printf %s "${PRIVATE_WORDS:-}")"; GAME_APP="$(find_game || true)"; '
    out = run("bash", "-c", script + "; ".join(f'printf "%s\\0" "${{{k}:-}}"' for k in keys))
    return dict(zip(keys, out.decode().split("\0")))


def private_words(env):
    words = {"the iPhone's ID": env["UDID"], "the team ID": env["TEAM"], "the home folder": str(Path.home()) + "/"}
    m = re.fullmatch(r"[^:]+: (.+) \((\w+)\)", env["IDENTITY"])
    if m:
        words["the certificate's name"], words["the certificate's ID"] = m.groups()
    mail = subprocess.run(["git", "config", "--global", "user.email"], capture_output=True, text=True).stdout.strip()
    if mail and "noreply" not in mail:
        words["an email address"] = mail
    for i, w in enumerate(filter(None, (w.strip() for w in env["PRIVATE_WORDS"].split(","))), 1):
        words[f"private word {i} from .env"] = w
    return {k: v.lower().encode() for k, v in words.items() if len(v) > 4}


def git_blobs():
    """Every version of every file git keeps, with a path it had."""
    paths = {}
    for line in run("git", "rev-list", "--objects", "--all", "--reflog").decode().splitlines():
        sha, _, path = line.partition(" ")
        paths.setdefault(sha, path)
    out, at = run("git", "cat-file", "--batch", data="\n".join(paths).encode()), 0
    while at < len(out):
        end = out.index(b"\n", at)
        sha, kind, size = out[at:end].decode().split()
        body = out[end + 1:end + 1 + int(size)]
        at = end + 2 + int(size)
        if kind == "blob":
            yield f"history: {paths[sha]} ({sha[:7]})", paths[sha], body
        elif kind == "commit":
            yield f"commit message {sha[:7]}", "", body.partition(b"\n\n")[2]


def current_files():
    for name in run("git", "ls-files", "-z", "--cached", "--others", "--exclude-standard").decode().split("\0"):
        if name and (ROOT / name).is_file():
            yield name, name, (ROOT / name).read_bytes()


def zip_files(path):
    with zipfile.ZipFile(path) as z:
        for i in z.infolist():
            if not i.is_dir():
                yield f"{Path(path).name}: {i.filename}", i.filename, z.read(i)


def main():
    env = settings()
    words, found, seen = private_words(env), set(), 0
    game = {}  # size: files of the game with that size; hashed only when one of ours is as big
    for folder, _, names in os.walk(env["GAME_APP"] or "/nonexistent"):
        for n in names:
            p = Path(folder, n)
            if not p.is_symlink() and p.stat().st_size > 64:
                game.setdefault(p.stat().st_size, []).append(p)
    if not game:
        print("note: the game wasn't found, so nothing was compared with its files")
    sources = [("files", current_files()), ("history", git_blobs())] + [(z, zip_files(z)) for z in sys.argv[1:]]
    for source, items in sources:
        count = 0
        for label, name, body in items:
            count += 1
            low = body.lower()
            found |= {(label, what) for what, w in words.items() if w in low or w in name.lower().encode()}
            found |= {(label, what) for what, rx in SECRETS.items() if re.search(rx, body)}
            if NEVER.search(name):
                found.add((label, "a kind of file that is never shared"))
            if len(body) in game and any(hashlib.sha256(p.read_bytes()).digest() == hashlib.sha256(body).digest() for p in game[len(body)]):
                found.add((label, "a file of the game"))
            if source in ("files", "history") and (len(body) > 1_000_000 or body[:4] in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe")):
                found.add((label, "a program file or over 1 MB, which doesn't belong in the project"))
        print(f"checked {count} in {Path(source).name}")
        seen += count
    for author in sorted(set(run("git", "log", "--all", "--format=%ae%n%ce").decode().split())):
        if "noreply" not in author:
            found.add(("commit author", "an email address that isn't GitHub's private kind"))
    for label, what in sorted(found):
        print(f"FOUND {what}: {label}")
    print("nothing found" if not found else f"{len(found)} to look at")
    sys.exit(bool(found))


if __name__ == "__main__":
    main()
