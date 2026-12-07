#!/usr/bin/env python3
"""How many entities does a build hold on a device - and what happens beyond that?

    uv run capacity.py instinct2x 12 18 24 28            n switches each
    uv run capacity.py instinct2x 24 --mixed             every supported type, repeated up to n
    uv run capacity.py instinct2x 24 --ref v2.3.0        a build of that release instead of this tree
    uv run capacity.py instinct2x 24 --first-ref v2.3.0  2.3.0 imports and stores, this tree takes over
    uv run capacity.py instinct2x 24 --tree DIR          a build of the widget in DIR (a copy, an experiment)
    uv run capacity.py instinct2x 20 --nested 4          the n entities in 4 nested groups, 5 each
    uv run capacity.py instinct2x 24 --extra-groups 4    n at the root, and 4 nested groups of 3 more

For every n the mock gets a group of n entities, then a release build pointed at it is run through
what a watch goes through: a first launch (import, refresh, store), relaunches on the stored list
(load, refresh, store - what every later launch does), one toggle, a walk through the list and a
last relaunch.  Per launch it records how many entities were refreshed, whether the group had to
be imported again (nothing was stored), the memory in use and any crash.

Nested groups (old-style group.* members of the imported group): --nested K puts the n entities into
K groups that the root lists instead of them (--shared: each of them lists all n), --extra-groups K
adds K groups of --group-size further switches next to the n at the root.  What counts as complete
is every entity of the layout, the groups included (--expect tree, a sub-menu build); --expect root
is a build that leaves nested groups out (only the root's own members), --expect members one that
imports their members into the one list without entities for the groups.  The use phase enters the
first group when select sends nothing, toggles there, walks the group and goes back.

One line of JSON per n is printed as it finishes (RESULT ...) and appended to
work/capacity/results.jsonl, and a table is printed at the end.  Everything lands under work/capacity/.  The simulator is restarted for every n, so a crash cannot leak into
the next one.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ciqsim import Sim, MOCK_HTTPS, HERE, WORK, log

OUT = os.path.join(WORK, "capacity")


def sh(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True)


def build(device, ref, group="big", tree=None):
    """A release build of this tree (ref None), of a git ref or of the widget directory `tree`, pointed
    at the mock.  Release also on the full-memory devices: a debug build has a different memory
    footprint."""
    label = re.sub(r"[^A-Za-z0-9]+", "-", ref or os.path.basename(os.path.normpath(tree or "tree")))
    host = MOCK_HTTPS          # on every device: releases up to 2.3.0 accept nothing but https
    tree = os.path.abspath(tree or os.path.join(HERE, "..", ".."))
    if ref:
        repo = sh("git", "-C", HERE, "rev-parse", "--show-toplevel").stdout.strip()
        if sh("git", "-C", repo, "rev-parse", "-q", "--verify", ref + "^{commit}").returncode:
            ref = "origin/" + ref
        tree = os.path.join(OUT, "tree-" + label)
        shutil.rmtree(tree, ignore_errors=True)
        os.makedirs(tree)
        ar = subprocess.Popen(["git", "-C", repo, "archive", ref, "widget"], stdout=subprocess.PIPE)
        subprocess.run(["tar", "-x", "-C", tree, "--strip-components=1"], stdin=ar.stdout, check=True)
        if ar.wait():
            sys.exit(f"cannot export {ref}")
    src = os.path.join(OUT, f"src-{label}-{device}")
    prg = os.path.join(OUT, f"{label}-{device}.prg")
    r = sh(os.path.join(HERE, "mkvariant.sh"), tree, src, f"host={host}", "accessToken=TESTTOKEN", f"group={group}")
    if r.returncode:
        sys.exit("mkvariant failed:\n" + r.stdout + r.stderr)
    if os.path.exists(prg):
        os.remove(prg)
    r = sh(os.path.join(HERE, "build.sh"), src, device, prg, "release")
    if not os.path.exists(prg):
        sys.exit("build failed:\n" + r.stdout[-3000:])
    m = re.search(r"Foreground:\s*\n\s*Code: (\d+) bytes\s*\n\s*Data: (\d+) bytes", r.stdout)
    static = int(m.group(1)) + int(m.group(2)) if m else None
    log(f"built {label} for {device}: {static} bytes of code and data")
    return prg, label, static


def switches(mock, ids):
    for i, eid in enumerate(ids):
        mock._call("/_test/set", {"entity_id": eid, "state": "on" if i % 2 else "off",
                                  "attributes": {"friendly_name": eid.split(".", 1)[1].replace("_", " ").title()}})


def make_layout(mock, n, mixed, nested=0, shared=False, extra=0, size=3):
    """group.big as make_group() makes it, with nested groups (group.sub1, group.sub2, ...; named
    "Group 1", ...): with `nested` the n entities go into that many groups, as evenly as they go,
    which group.big lists in their place (`shared`: every group lists all n); with `extra` group.big
    lists its n entities and that many groups of `size` further switches.  Returns the ids group.big
    lists and the groups, {id: member ids}."""
    ids = make_group(mock, n, mixed)
    groups = {}
    if nested:
        for k in range(nested):
            groups[f"group.sub{k + 1}"] = list(ids) if shared else ids[k * n // nested:(k + 1) * n // nested]
        root = list(groups)
    else:
        root = list(ids)
        for k in range(extra):
            more = [f"switch.extra_{k + 1}_{j + 1}" for j in range(size)]
            switches(mock, more)
            groups[f"group.sub{k + 1}"] = more
        root += list(groups)
    for k, (gid, members) in enumerate(groups.items()):
        mock._call("/_test/set", {"entity_id": gid, "state": "on",
                                  "attributes": {"friendly_name": f"Group {k + 1}", "entity_id": members}})
    if groups:
        mock._call("/_test/set", {"entity_id": "group.big", "state": "on",
                                  "attributes": {"friendly_name": "Big", "entity_id": root}})
    return root, groups


def expected(root, groups, expect):
    """The ids a build should hold: every entity of the layout (tree), the root's own members (root:
    nested groups left out), or every entity but the groups (members: their members in one list)."""
    ids = [e for e in root if e not in groups]
    if expect != "root":
        ids += [e for m in groups.values() for e in m]
        if expect == "tree":
            ids += list(groups)
    return set(ids)


def make_group(mock, n, mixed):
    """group.big with n entities: switches, or - mixed - the mock's own group.all (one entity of
    every supported type) with copies of its members appended until there are n."""
    mock.reset()
    if mixed:
        states = mock._call("/_test/state")
        members = states["group.all"]["attributes"]["entity_id"]
        ids = []
        for k in range(n):
            src = members[k % len(members)]
            if k < len(members):
                ids.append(src)
                continue
            domain, name = src.split(".", 1)
            eid = f"{domain}.{name}_{k // len(members) + 1}"
            attrs = dict(states[src].get("attributes") or {})
            attrs["friendly_name"] = f"{attrs.get('friendly_name', name)} {k // len(members) + 1}"
            mock._call("/_test/set", {"entity_id": eid, "state": states[src]["state"], "attributes": attrs})
            ids.append(eid)
    else:
        ids = [f"switch.room_light_{i:03d}" for i in range(1, n + 1)]
        for i, eid in enumerate(ids):
            mock._call("/_test/set", {"entity_id": eid, "state": "on" if i % 2 else "off",
                                      "attributes": {"friendly_name": f"Room Light {i + 1:03d}"}})
    mock._call("/_test/set", {"entity_id": "group.big", "state": "on",
                              "attributes": {"friendly_name": "Big", "entity_id": ids}})
    return ids


def wait_quiet(mock, since, quiet=7, limit=300, idle_limit=45):
    """Wait until the widget has stopped sending requests.  False when it never sent any."""
    last, quiet_since, t0 = -1, time.time(), time.time()
    while time.time() - t0 < limit:
        cnt = len([e for e in mock.log() if e["ts"] > since])
        if cnt != last:
            last, quiet_since = cnt, time.time()
        elif cnt > 0 and time.time() - quiet_since > quiet:
            return True
        elif cnt == 0 and time.time() - quiet_since > idle_limit:
            return False
        time.sleep(1.0)
    return False


def crash_of(sim, mark):
    text = sim.crashes_since(mark)
    m = re.search(r"Error:\s*(.+)", text)
    return m.group(1).strip() if m else ("yes" if text.strip() else "")


def open_entities(sim):
    """On a device without glances the widget starts on its page of the widget loop ("HassControl"),
    and a tap - the select button where there is no touch screen - opens the entity view from
    there.  Every phase needs that view up: it is the one that loads an icon for every redraw,
    which on a colour display is the largest single allocation."""
    if sim.dev.glance_kb or not re.search(r"hass\s*control", sim.ocr(), re.I):
        return False
    if sim.dev.touch:
        w, h = sim.display_size()
        sim.tap(w // 2, h // 2)
    else:
        sim.select()
    time.sleep(1.5)
    return True


def launch_phase(sim, mock, prg, fresh, tag, want, groups=(), follows=True):
    """Push and launch a build, wait for its requests to stop, and report what it did: `refreshed`
    counts the ids of `want` it fetched, `extra` the others - but group.big, and the nested `groups`
    an import fetches for their members in a build that `follows` them."""
    since, mark = time.time(), sim.crash_mark()
    if fresh:
        sim.push(prg)
    else:
        sim.push(prg, fresh_settings=True, fresh_storage=False)
    launched = sim.launch()
    settled = wait_quiet(mock, since)
    time.sleep(4)                      # the deferred finish stores the list after the last response
    open_entities(sim)
    _, img = sim.shot(tag)
    text = sim.ocr(img)
    reqs = [e for e in mock.log() if e["ts"] > since]
    states = [e for e in reqs if e["method"] == "GET" and "/api/states/" in e["path"]]
    fetched = {e["path"].rsplit("/", 1)[1] for e in states} - {"group.big"}
    imported = len([e for e in states if e["path"].endswith("/group.big")])
    extra = fetched - want - (set(groups) if imported and follows else set())
    used, total = sim.memory()
    low = re.search(r"only\s+(\d+)\s*of\s*(\d+)", text, re.I)
    return {"phase": tag, "launched": launched, "settled": settled, "group_gets": imported,
            "refreshed": len(fetched & want), "extra": sorted(extra),
            "bad_status": sorted({e.get("status") for e in reqs} - {200}),
            "mem": [used, total], "crash": crash_of(sim, mark),
            "message": ("import cut to %s of %s" % low.groups()) if low
                       else "group too large" if re.search(r"too\s*large", text, re.I) else ""}


def use_phase(sim, mock, n, nested=False):
    """A toggle on the first entity and a walk through the list, on the build that is running.  With
    nested groups the first entity may be a group: when select sends nothing, it entered the group,
    and a second select (past the guard against a double press) toggles the group's first member.
    The walk is then one through the group, and back has to show the group's card again ("Group 1")
    - and a second back, at the root, to leave the widget."""
    since, mark = time.time(), sim.crash_mark()
    res = {"phase": "use"}
    open_entities(sim)
    sim.select()
    called = mock.wait_request(r"/api/services/", timeout=4 if nested else 10, since=since, method="POST") is not None
    if nested and not called:
        res["entered"] = True
        time.sleep(1.0)
        sim.shot("in-group")
        sim.select()
        called = mock.wait_request(r"/api/services/", timeout=10, since=since, method="POST") is not None
    time.sleep(4)                      # a lock or cover is refreshed again 2 s later
    for _ in range(min(n, 14)):
        sim.next_page()
        time.sleep(0.3)
    time.sleep(1.5)
    sim.shot("after-walk")
    used, total = sim.memory()
    res.update({"toggle_sent": called, "mem": [used, total], "running": sim.running()})
    if res.get("entered"):
        # By the screen: the simulator's status bar may still show the widget's memory once it has
        # ended (seen on the Instinct 2X), so sim.running() cannot tell.
        group = re.compile(r"gr[o0]up\s*[1lI|]", re.I)
        sim.back()
        time.sleep(1.5)
        _, img = sim.shot("after-back")
        res["back_to_group"] = bool(group.search(sim.ocr(img)))
        sim.back()
        time.sleep(2.5)
        _, img = sim.shot("after-root-back")
        res["root_back_leaves"] = not group.search(sim.ocr(img))
    res["crash"] = crash_of(sim, mark)
    return res


def one(device, n, prg, first_prg, label, mixed, relaunches, outdir, layout=None):
    """`layout`: the nested groups, as main() takes them from the command line (see make_layout()),
    with "expect" - what counts as complete (see expected())."""
    layout = dict(layout or {})
    expect = layout.pop("expect", "tree")
    kind, name = ("mixed", f"mixed{n}") if mixed else ("switches", f"big{n}")
    if layout.get("nested"):
        shared = " shared" if layout.get("shared") else ""
        kind += f" in {layout['nested']}{shared} groups"
        name += f"-in{layout['nested']}{shared.strip()}"
    elif layout.get("extra"):
        kind += f" + {layout['extra']} groups of {layout['size']}"
        name += f"-plus{layout['extra']}x{layout['size']}"
    sim = Sim(device, os.path.join(outdir, f"{label}-{device}-{name}"))
    mock = sim.mock_https
    root, groups = make_layout(mock, n, mixed, **layout)
    want = expected(root, groups, expect)
    walk = min([len(m) for m in groups.values()] or [n]) if layout.get("nested") else n
    res = {"device": device, "build": label, "group": kind, "n": n, "expect": expect, "want": len(want),
           "phases": []}
    try:
        sim.start()
        res["phases"].append(launch_phase(sim, mock, first_prg or prg, True, "first", want, groups, expect != "root"))
        for i in range(relaunches):
            res["phases"].append(launch_phase(sim, mock, prg, False, f"relaunch{i + 1}", want, groups, expect != "root"))
        if not res["phases"][-1]["crash"]:
            res["phases"].append(use_phase(sim, mock, walk, bool(layout.get("nested"))))
            res["phases"].append(launch_phase(sim, mock, prg, False, "last", want, groups, expect != "root"))
    finally:
        sim.stop()
    res["verdict"] = verdict(res, len(want))
    print("RESULT " + json.dumps(res, ensure_ascii=False), flush=True)
    with open(os.path.join(outdir, "results.jsonl"), "a") as f:
        f.write(json.dumps(res, ensure_ascii=False) + "\n")
    return res


def verdict(res, n):
    """complete: every launch refreshed all n from the stored list; anything else names what fell
    short, or what came on top (requests for entities the build should not hold, a group that back
    did not return to)."""
    notes = []
    for p in res["phases"]:
        if p.get("crash"):
            return f"CRASH in {p['phase']}: {p['crash']}"
    first = res["phases"][0]
    if first.get("message"):
        notes.append(first["message"])
    if first["refreshed"] < n and not first.get("message"):
        notes.append(f"first refresh {first['refreshed']}/{n}")
    later = [p for p in res["phases"][1:] if p["phase"] != "use"]
    imported = [p["phase"] for p in later if p["group_gets"]]
    if imported == [later[0]["phase"]] and len(later) > 1:
        # Once, then from storage: what an update does that re-imports for a new stored form.
        notes.append(f"imported again once ({imported[0]})")
    elif imported:
        notes.append("not stored (imported again)")
    short = [p["refreshed"] for p in later if p["refreshed"] < n]
    if short:
        notes.append(f"relaunch refresh {min(short)}/{n}")
    extra = sorted({e for p in res["phases"] for e in p.get("extra", ())})
    if extra:
        notes.append(f"{len(extra)} more fetched ({', '.join(extra[:3])}{', ...' if len(extra) > 3 else ''})")
    use = [p for p in res["phases"] if p["phase"] == "use"]
    if use and not use[0]["toggle_sent"]:
        notes.append("toggle not sent")
    if use and use[0].get("entered"):
        if not use[0].get("back_to_group"):
            notes.append("back did not return to the group")
        if not use[0].get("root_back_leaves"):
            notes.append("back at the root kept the widget")
    return "complete" if not notes else "; ".join(notes)


def table(results):
    """One row per n; where the layout's entities are not n (nested groups), n is followed by how
    many the build should hold, in brackets."""
    lines = ["| device | build | group | n | first | relaunches | free after (kB) | verdict |",
             "|---|---|---|---:|---:|---|---:|---|"]
    for r in results:
        ph = r["phases"]
        later = [p for p in ph[1:] if p["phase"] != "use"]
        mem = [p["mem"] for p in ph if p.get("mem") and p["mem"][0] is not None and not p.get("crash")]
        free = f"{mem[-1][1] - mem[-1][0]:.1f}" if mem else "-"
        n = r["n"] if r.get("want", r["n"]) == r["n"] else f"{r['n']} ({r['want']})"
        lines.append(f"| {r['device']} | {r['build']} | {r['group']} | {n} | {ph[0]['refreshed']} | "
                     f"{' '.join(str(p['refreshed']) for p in later) or '-'} | {free} | {r['verdict']} |")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("device")
    ap.add_argument("n", nargs="+", type=int, help="group sizes to try")
    ap.add_argument("--mixed", action="store_true", help="every supported entity type instead of switches only")
    ap.add_argument("--ref", help="build this git ref instead of the working tree")
    ap.add_argument("--first-ref", help="the first launch uses a build of this git ref (an update on stored data)")
    ap.add_argument("--tree", help="build the widget in this directory instead of the working tree (its name is the label)")
    ap.add_argument("--nested", type=int, default=0, metavar="K", help="the n entities in K nested groups, which the root lists instead")
    ap.add_argument("--shared", action="store_true", help="with --nested: every group lists all n entities")
    ap.add_argument("--extra-groups", type=int, default=0, metavar="K", help="the root lists its n entities and K nested groups")
    ap.add_argument("--group-size", type=int, default=3, help="switches in each of the --extra-groups (default 3)")
    ap.add_argument("--expect", choices=("tree", "root", "members"), default="tree",
                    help="what the build holds of nested groups: all of it (default), nothing (root), their members only")
    ap.add_argument("--relaunches", type=int, default=3)
    a = ap.parse_args()
    if a.tree and a.ref:
        ap.error("--tree and --ref exclude each other")
    layout = {"nested": a.nested, "shared": a.shared, "extra": a.extra_groups, "size": a.group_size,
              "expect": a.expect}

    os.makedirs(OUT, exist_ok=True)
    print(sh(os.path.join(HERE, "mocks.sh"), "start").stdout, end="")
    prg, label, static = build(a.device, a.ref, tree=a.tree)
    first_prg = None
    if a.first_ref:
        first_prg, first_label, _ = build(a.device, a.first_ref)
        label = f"{first_label}>{label}"
    results = []
    for n in a.n:
        try:
            results.append(one(a.device, n, prg, first_prg, label, a.mixed, a.relaunches, OUT, layout))
        except Exception as e:                      # a simulator that would not start, mostly
            log(f"n={n}: {e}")
            print("RESULT " + json.dumps({"device": a.device, "build": label, "n": n, "error": str(e)[:200]}), flush=True)
    print()
    print(f"code and data of {label} on {a.device}: {static} bytes")
    print(table(results))
    return 1 if any(r["verdict"].startswith("CRASH") for r in results) else 0


if __name__ == "__main__":
    sys.exit(main())
