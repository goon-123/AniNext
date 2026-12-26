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
    """Samples in all, samples at work, and for each function the samples it was on the stack."""
    lines = main_thread(text)
    if not lines:
        return 0, 0, {}, {}
    top = min(depth for depth, *_ in lines)
    total = sum(count for depth, count, *_ in lines if depth == top)
    idle, own, others, stack = 0, collections.Counter(), collections.Counter(), []
    for depth, count, name, library in lines:
        while stack and stack[-1][0] >= depth:
            stack.pop()
        if IDLE.match(name) and not any(IDLE.match(above) for _, above in stack):
            idle += count
        # A function that calls itself counts once.
        if all(above != name for _, above in stack):
            (own if library.startswith("AnimeCompanion") else others)[name] += count
        stack.append((depth, name))
    return total, max(0, total - idle), own, others


def report(text, name, limit=45):
    total, busy, own, others = summary(text)
    if not total:
        return f"Scroll profile {name}: nothing recorded in {len(text)} characters: {text[:300]!r}"
    out = [f"Scroll profile {name}: main thread at work {100 * busy // total}% of {total} samples"]
    for title, counts in (("AniNext", own), ("Apple", others)):
        out.append(f"  {title}:")
        out += [f"    {100 * count / total:5.1f}%  {function[:170]}" for function, count in counts.most_common(limit)]
    return "\n".join(out)


if __name__ == "__main__":
    with open(sys.argv[1], errors="replace") as file:
        print(report(file.read(), sys.argv[2] if len(sys.argv) > 2 else "page"))
