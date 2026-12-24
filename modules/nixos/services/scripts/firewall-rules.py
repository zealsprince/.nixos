"""Read and change OpenSnitch rules on disk, for agents.

Runs as root through a passwordless sudo rule, so anything running as me can
call it. Reads always work. Changes need the window `agent-firewall` opens.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import sys
import syslog
import time

RULES_DIR = "@rulesDir@"
REMOVED_DIR = "@stateDir@/removed"
WINDOW_FILE = "@windowFile@"

# These keep the VPN up
PROTECTED = ("00-nixos-", "wg-mullvad")

# A missing file here is gone. Anywhere else it can be an unmounted drive, or a
# path that only exists inside a sandbox.
PRUNABLE = ("/nix/store/", "/home/", "/ramdisk/", "/tmp/")


def die(message, code=1):
    print(f"firewall-rules: {message}", file=sys.stderr)
    sys.exit(code)


def audit(message):
    caller = os.environ.get("SUDO_USER", "root")
    syslog.syslog(syslog.LOG_NOTICE, f"{caller}: {message}")
    print(message)


def seconds_left():
    try:
        with open(WINDOW_FILE) as f:
            until = float(f.read())
    except (FileNotFoundError, ValueError):
        return 0

    # Boot time can't be moved by a clock change, and it runs through suspend
    return max(0, until - time.clock_gettime(time.CLOCK_BOOTTIME))


def need_window():
    if seconds_left() <= 0:
        die("no window open. Andrew opens one with: agent-firewall <duration>", 2)


def rule_file(name):
    if not re.fullmatch(r"[A-Za-z0-9._-]+", name) or name.startswith("."):
        die(f"not a rule name: {name}")

    return os.path.join(RULES_DIR, name + ".json")


def load_rules():
    rules = {}

    for entry in sorted(os.scandir(RULES_DIR), key=lambda e: e.name):
        if not entry.name.endswith(".json") or not entry.is_file():
            continue

        try:
            with open(entry.path) as f:
                rules[entry.name[: -len(".json")]] = json.load(f)
        except (OSError, ValueError) as err:
            print(f"firewall-rules: skipped {entry.name}: {err}", file=sys.stderr)

    return rules


def conditions(rule):
    operator = rule.get("operator") or {}

    if operator.get("type") == "list":
        return operator.get("list") or []

    return [operator]


def process_path(rule):
    for condition in conditions(rule):
        if condition.get("operand") == "process.path" and condition.get("type") == "simple":
            return condition.get("data")

    return None


def describe(name, rule):
    wants = " and ".join(f"{c.get('operand')}={c.get('data')}" for c in conditions(rule))
    state = "" if rule.get("enabled") else " (disabled)"
    why = f"\n    {rule['description']}" if rule.get("description") else ""

    return f"{rule.get('action')}{state} {wants}\n    {name}, {rule.get('created')}{why}"


def write_new(path, raw):
    # The daemon loads a rule on a write event and ignores renames, so this is
    # one write to the final path instead of a temp file moved into place.
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        os.write(fd, raw)
    finally:
        os.close(fd)


def drop(name):
    if name.startswith(PROTECTED):
        die(f"{name} is protected")

    path = rule_file(name)
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except FileNotFoundError:
        die(f"no rule named {name}")

    os.makedirs(REMOVED_DIR, mode=0o700, exist_ok=True)
    write_new(os.path.join(REMOVED_DIR, f"{time.time_ns()}~{name}.json"), raw)

    os.unlink(path)
    audit(f"removed {name}")


def cmd_status(_args):
    left = int(seconds_left())
    print(f"window open, {left // 3600}h{left % 3600 // 60:02d}m left" if left else "window closed")


def cmd_list(args):
    for name, rule in load_rules().items():
        if args.action and rule.get("action") != args.action:
            continue
        if args.agent and not name.startswith("agent-"):
            continue

        text = describe(name, rule)
        if args.text and args.text.lower() not in text.lower():
            continue

        print(text)


def cmd_allow(args):
    need_window()

    path = os.path.realpath(args.path)
    if not os.path.isabs(args.path) or not os.path.isfile(path):
        die(f"not an absolute path to a file: {args.path}")

    # The daemon matches the running executable. For a script that's its
    # interpreter, and for a Nix wrapper it's the program the wrapper starts.
    with open(path, "rb") as f:
        if f.read(4) != b"\x7fELF":
            die(f"{path} is a script or wrapper, allow the binary it runs")

    denies = {
        name: rule
        for name, rule in load_rules().items()
        if rule.get("enabled") and rule.get("action") != "allow" and process_path(rule) == path
    }

    # One matching deny beats every allow
    if denies and not args.replace_deny:
        for name, rule in denies.items():
            print(describe(name, rule), file=sys.stderr)
        die("denied by the rules above. --replace-deny removes them", 3)

    parts = [("process.path", path)]
    if args.host:
        parts.append(("dest.host", args.host))
    if args.port:
        parts.append(("dest.port", str(args.port)))

    operators = [
        {"operand": operand, "data": data, "type": "simple", "list": [], "sensitive": False}
        for operand, data in parts
    ]
    operator = operators[0]
    if len(operators) > 1:
        operator = {"operand": "list", "data": "", "type": "list", "list": operators, "sensitive": False}

    slug = re.sub(r"[^a-z0-9]+", "-", os.path.basename(path).lower()).strip("-")[:40]
    digest = hashlib.sha256(repr(parts).encode()).hexdigest()[:10]
    name = f"agent-allow-{slug}-{digest}"
    now = datetime.datetime.now().astimezone().isoformat(timespec="seconds")

    for deny in denies:
        drop(deny)

    if os.path.exists(rule_file(name)):
        print(f"already allowed by {name}")
        return

    rule = {
        "created": now,
        "updated": now,
        "name": name,
        "description": args.why,
        "action": "allow",
        "duration": "always",
        "operator": operator,
        "enabled": True,
        "precedence": False,
        "nolog": False,
    }
    write_new(rule_file(name), json.dumps(rule, indent=2).encode())
    audit(f"added {name}: " + " and ".join(f"{k}={v}" for k, v in parts))


def cmd_remove(args):
    need_window()

    for name in args.names:
        drop(name)


def cmd_restore(args):
    need_window()

    path = rule_file(args.name)
    try:
        copies = [f for f in os.listdir(REMOVED_DIR) if f.partition("~")[2] == args.name + ".json"]
    except FileNotFoundError:
        copies = []

    if not copies:
        die(f"no removed rule named {args.name}")
    if os.path.exists(path):
        die(f"{args.name} already exists")

    newest = max(copies, key=lambda f: int(f.partition("~")[0]))
    with open(os.path.join(REMOVED_DIR, newest), "rb") as f:
        write_new(path, f.read())
    audit(f"restored {args.name}")


def cmd_prune(args):
    if args.apply:
        need_window()

    dead = []
    for name, rule in load_rules().items():
        path = process_path(rule)
        if not path or not path.startswith(PRUNABLE) or name.startswith(PROTECTED):
            continue
        if not os.path.lexists(path):
            dead.append(name)
            print(f"{rule.get('action')} {path}\n    {name}")

    print(f"{len(dead)} rules for programs that no longer exist")

    if args.apply:
        for name in dead:
            drop(name)


def cmd_close(_args):
    try:
        os.unlink(WINDOW_FILE)
    except FileNotFoundError:
        pass
    audit("window closed")


def main():
    parser = argparse.ArgumentParser(prog="firewall-rules")
    commands = parser.add_subparsers(required=True, metavar="command")

    def command(name, run, text):
        sub = commands.add_parser(name, help=text)
        sub.set_defaults(run=run)
        return sub

    command("status", cmd_status, "whether changes are allowed right now")

    sub = command("list", cmd_list, "show rules, any time")
    sub.add_argument("text", nargs="?", help="only rules containing this")
    sub.add_argument("--action", choices=["allow", "deny", "reject"])
    sub.add_argument("--agent", action="store_true", help="only rules an agent added")

    sub = command("allow", cmd_allow, "allow one binary")
    sub.add_argument("path")
    sub.add_argument("--host", help="only to this hostname")
    sub.add_argument("--port", type=int, help="only to this port")
    sub.add_argument("--why", required=True, help="stored as the rule's description")
    sub.add_argument("--replace-deny", action="store_true", help="remove denies on the same binary")

    sub = command("remove", cmd_remove, "remove rules by name, keeping a copy")
    sub.add_argument("names", nargs="+")

    sub = command("restore", cmd_restore, "bring back a removed rule")
    sub.add_argument("name")

    sub = command("prune", cmd_prune, "show rules whose program is gone")
    sub.add_argument("--apply", action="store_true", help="remove them")

    command("close", cmd_close, "end the window now")

    args = parser.parse_args()
    if os.geteuid() != 0:
        die("needs root, run: sudo -n firewall-rules ...")

    syslog.openlog("firewall-rules")
    args.run(args)


main()
