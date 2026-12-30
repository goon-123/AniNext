#!/usr/bin/env python3
"""Sums up what the main thread did in a macOS `sample` report.

    scroll-profile.py <report> [name]

A report is a tree of stacks with the number of samples each was seen in. This
prints how much of the time the main thread worked, and which functions that
work was in: AniNext's own, and Apple's.
"""
import collections
import re
import sys

LINE = re.compile(r"^([ +!:|]*)(\d+) (.+?)  \(in ([^)]+)\)")
IDLE = re.compile(r"^(mach_msg|mach_msg2_trap|mach_msg_overwrite|__psynch_|__ulock_wait|semaphore_wait)")
TEST = re.compile(r"^(__XCTPerformOnMainRunLoop|_AXXMIG|___AXXMIG|_handleNonMainThreadCallback)")


def main_thread(text):
    """The main thread's lines as (depth, samples, function, library)."""
    inside, found = False, []
    for line in text.splitlines():
        if re.match(r"^\s+\d+ Thread_", line):
            if inside:
                break
            # It comes first. Its name is "<multiple>" when it also ran other queues.
            inside = True
            continue
        if not inside:
            continue
        match = LINE.match(line)
        if match:
            found.append((len(match[1]), int(match[2]), match[3], match[4]))
        elif found and not line.strip():
            break
    return found


def summary(text):
    """Samples in all, samples at work, those of the test's own questions about the
    screen, and for each function the samples it was on the stack and at its end."""
    lines = main_thread(text)
    if not lines:
        return 0, 0, 0, {}, {}, {}
    top = min(depth for depth, *_ in lines)
    total = sum(count for depth, count, *_ in lines if depth == top)
    idle, test, own, others, ends = 0, 0, collections.Counter(), collections.Counter(), collections.Counter()
    stack = []
    for index, (depth, count, name, library) in enumerate(lines):
        while stack and stack[-1][0] >= depth:
            stack.pop()
        above = [entry[1] for entry in stack]
        stack.append((depth, name))
        if any(IDLE.match(other) or TEST.match(other) for other in above):
            continue
        if TEST.match(name):
            test += count
            continue
        if IDLE.match(name):
            idle += count
            continue
        ours = library.startswith("AnimeCompanion")
        # A function that calls itself counts once.
        if name not in above:
            (own if ours else others)[name] += count
        below = 0
        for other in lines[index + 1:]:
            if other[0] <= depth:
                break
            if other[0] == next_depth(lines, index):
                below += other[1]
        if count > below:
            ends[name] += count - below
    return total, max(0, total - idle - test), test, own, others, ends


def next_depth(lines, index):
    return lines[index + 1][0] if index + 1 < len(lines) else -1


def report(text, name, limit=45):
    total, busy, test, own, others, ends = summary(text)
    if not total:
        return f"Scroll profile {name}: nothing recorded in {len(text)} characters: {text[:300]!r}"
    out = [f"Scroll profile {name}: main thread at work {100 * busy // total}% of {total} samples, "
           f"and {100 * test // total}% answering the test"]
    for title, counts in (("AniNext", own), ("Apple", others), ("Where the time ends", ends)):
        # What every sample goes through says nothing.
        found = [(function, count) for function, count in counts.most_common() if count < 0.9 * total]
        out.append(f"  {title}:")
        out += [f"    {100 * count / total:5.1f}%  {function[:170]}" for function, count in found[:limit]]
    return "\n".join(out)


if __name__ == "__main__":
    with open(sys.argv[1], errors="replace") as file:
        print(report(file.read(), sys.argv[2] if len(sys.argv) > 2 else "page"))
