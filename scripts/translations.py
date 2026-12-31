#!/usr/bin/env python3
"""The app's translations.

Translations/<language>.json maps every English text to its translation, with %@ for
each value ("%@ episodes"). In the code a text is either a literal SwiftUI looks up
itself (Text("Save")) or one wrapped in L("...") (Sources/AnimeCore/Phrases.swift).

  python3 scripts/translations.py            what each language still misses
  python3 scripts/translations.py write      App/<language>.lproj from the JSON files
  python3 scripts/translations.py check      fails when a translation lost a value, or
                                             the .lproj files are older than the JSON
  python3 scripts/translations.py missing es prints the texts Spanish lacks, as JSON
"""
import bisect, glob, itertools, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FOLDERS = ("App", "Sources/AnimeCore")
CLOSE = {")": "(", "]": "[", "}": "{"}
# Calls whose text is a LocalizedStringKey. The number says which plain argument is one.
VIEWS = {"Text", "Label", "Button", "Toggle", "Section", "Picker", "TextField", "SecureField", "LabeledContent", "Link", "Menu", "NavigationLink",
         "ProgressView", "ContentUnavailableView", "DisclosureGroup", "Stepper", "GroupBox", "Tab", "DatePicker", "Gauge", "ControlGroup", "ShareLink"}
MODIFIERS = {"navigationTitle", "accessibilityLabel", "accessibilityHint", "accessibilityValue", "alert", "confirmationDialog", "searchable",
             "accessibilityAction", "help", "badge", "accessibilityRotor", "accessibilityCustomContent", "accessibilityInputLabels"}
NAMES = {"systemImage", "image", "systemName", "id", "verbatim", "format", "value", "tag", "role", "identifier", "subject", "item"}


def literals(text):
    """Every string literal: place, text, the call around it and which argument it is."""
    lines = [0] + [m.end() for m in re.finditer("\n", text)]
    debug, open_ifs = set(), []
    for number, line in enumerate(text.split("\n"), 1):
        line = line.strip()
        if line.startswith("#if"): open_ifs.append("DEBUG" in line and "!DEBUG" not in line)
        elif line.startswith("#else") and open_ifs: open_ifs[-1] = False
        elif line.startswith("#endif") and open_ifs: open_ifs.pop()
        if any(open_ifs): debug.add(number)
    found, inner = [], []

    def end_of(i, hashes):
        """The end of the literal at i, and its text with %@ for each value."""
        i += hashes
        quote = '"""' if text.startswith('"""', i) else '"'
        i += len(quote)
        escape, end, parts, values = "\\" + "#" * hashes, quote + "#" * hashes, [], 0
        while not text.startswith(end, i):
            if not text.startswith(escape, i):
                parts.append(text[i]); i += 1; continue
            i += len(escape)
            if text[i] == "(":
                start, depth = i + 1, 0
                while True:
                    if text[i] == '"':
                        stop, words, plain = end_of(i, 0)
                        inner.append((i, stop, words, plain)); i = stop; continue
                    depth += {"(": 1, ")": -1}.get(text[i], 0); i += 1
                    if depth == 0: break
                special = re.search(r'specifier:\s*"(%[^"]*)"', text[start:i])
                parts.append("\0" + (special[1] if special else "%@")); values += 1
            elif text[i] == "u":
                stop = text.index("}", i); parts.append(chr(int(text[i + 2:stop], 16))); i = stop + 1
            else:
                parts.append({"n": "\n", "t": "\t", "r": "\r", "0": ""}.get(text[i], text[i])); i += 1
        return i + len(end), "".join(p[1:] if p.startswith("\0") else p for p in parts), quote == '"' and not hashes

    stack, i = [], 0
    while i < len(text):
        c = text[i]
        if text.startswith("//", i):
            i = text.find("\n", i)
            if i < 0: break
            continue
        if text.startswith("/*", i): i = text.index("*/", i) + 2; continue
        start = re.match(r'(#*)"', text[i:i + 6])
        if start:
            inner.clear(); stop, words, plain = end_of(i, len(start[1]))
            for a, b, w, p, nested in [(i, stop, words, plain, False)] + [(*x, True) for x in inner]:
                line = bisect.bisect_right(lines, a)
                if line in debug or not p: continue
                call, label, joined = "", "", False
                if nested:
                    before = re.search(r"\b(L|tr|both)\((?:[^()\"]*,\s*(?:\"[^\"]*\",\s*)?)?$", text[max(0, a - 200):a])
                    call = before[1] if before else "?"
                elif stack and stack[-1][0] == "(":
                    call, begin = stack[-1][1], stack[-1][2]
                    so_far, depth, argument, number = re.sub(r'"(?:[^"\\]|\\.)*"', '""', text[begin:a]), 0, "", 0
                    for ch in so_far:
                        depth += {"(": 1, "[": 1, "{": 1, ")": -1, "]": -1, "}": -1}.get(ch, 0)
                        if ch == "," and depth == 0: argument, number = "", number + 1; continue
                        if depth == 0: argument += ch
                    named = re.match(r"\s*(\w+)\s*:(?!:)", argument)
                    label = named[1] if named else str(number)
                    rest, depth, k = "", 0, b
                    while k < len(text) and depth >= 0 and len(rest) < 1500:
                        more = re.match(r'(#*)"', text[k:k + 6])
                        if more: saved = inner[:]; k = end_of(k, len(more[1]))[0]; inner[:] = saved; rest += "§"; continue
                        ch = text[k]; depth += {"(": 1, "[": 1, "{": 1, ")": -1, "]": -1, "}": -1}.get(ch, 0)
                        if ch == "," and depth == 0: break
                        if depth >= 0: rest += ch
                        k += 1
                    whole = re.split(r",(?![^(\[{]*[)\]}])", re.sub(r'"(?:[^"\\]|\\.)*"', "§", text[begin:a]))[-1] + "§" + rest
                    joined = mixed(whole) or "+" in argument or "??" in argument or bool(re.match(r"\s*(\+|\?\?)", text[b:b + 20]))
                elif stack: call = stack[-1][0]
                if re.search(r"[=!]=\s*$", text[max(0, a - 6):a]) or re.match(r"\s*[=!]=", text[b:b + 6]): call = "=="
                found.append({"line": line, "col": a - lines[line - 1] + 1, "a": a, "b": b, "text": w, "call": call, "label": label, "joined": joined, "nested": nested})
            i = stop; continue
        if c in "([{":
            name = re.search(r"([.\w$]+)(?:<[^<>()]*>)?$", text[max(0, i - 80):i]) if c == "(" else None
            stack.append((c, name[1] if name else "", i + 1))
        elif c in CLOSE and stack: stack.pop()
        i += 1
    return found


def mixed(argument):
    """Whether an argument chooses between a literal and a String: then none of its
    literals is a LocalizedStringKey, and each needs L()."""
    argument = re.sub(r"^\s*\w+\s*:(?!:)", "", argument)
    while True:
        smaller = re.sub(r"(?<=[\w)])\([^()]*\)|\[[^\[\]]*\]|\{[^{}]*\}", "·", argument)
        if smaller == argument: break
        argument = smaller
    argument = argument.replace("(", " ").replace(")", " ").replace("??", "·")
    pieces = re.split(r"(\?(?![.\w(\[])|(?<=\s):|:(?=\s))", argument)
    if len(pieces) < 3: return False
    ends = [piece.strip() for piece, after in zip(pieces[2::2], pieces[3::2] + [":"]) if after != "?"]
    return any(end != "§" for end in ends)


def looked_up_by_swiftui(item):
    call = item["call"]
    if item["nested"] or item["joined"] or item["label"] in NAMES: return False
    if call == "Label" and item["label"] != "0": return False
    return call in VIEWS or (call.startswith(".") and call[1:] in MODIFIERS)


def readable(text): return re.search(r"[^\W\d_]{2}", re.sub(r"%(?:@|\.?\d*l*[df])", "", text)) is not None


def used():
    """The texts in the code: those SwiftUI looks up, and those L() does."""
    views, phrases = {}, {}
    for folder in FOLDERS:
        for path in sorted(glob.glob(os.path.join(ROOT, folder, "**/*.swift"), recursive=True)):
            for item in literals(open(path, encoding="utf-8").read()):
                place = f"{os.path.relpath(path, ROOT)}:{item['line']}"
                if item["call"] in ("L", "tr", "both"): phrases.setdefault(item["text"], place)
                elif looked_up_by_swiftui(item) and readable(item["text"]): views.setdefault(item["text"], place)
    return views, phrases


def names():
    """Names that reach tr() as values: raw values, genres and statuses from the sites."""
    return json.load(open(os.path.join(ROOT, "Translations/names.json"), encoding="utf-8"))


VALUE = re.compile(r"%(?:(\d+)\$)?(@|\.\d+f)|%%")


def values(text): return sorted(m[2] for m in VALUE.finditer(text) if m[2])


def swiftui_entries(key, translation):
    """SwiftUI's key says what each value is: %lld for a whole number, %@ for the rest."""
    kinds = [m[2] for m in VALUE.finditer(key) if m[2]]
    if not kinds: return {key: translation}
    parts = VALUE.split(key)
    result = {}
    options = [("%@", "%lld") if kind == "@" else ("%" + kind,) for kind in kinds]
    for chosen in itertools.product(*options):
        order = iter(chosen); there = VALUE.sub(lambda m: next(order), key.replace("%%", "%"))
        there = re.sub(r"%(?!@|lld|\.\d+f)", "%%", there)
        plain, count = translation, 0
        def value(m):
            nonlocal count
            if not m[2]: return "%%"
            index = int(m[1]) - 1 if m[1] else count
            count += 1
            return f"%{index + 1}$" + chosen[index][1:] if m[1] else chosen[index]
        said = VALUE.sub(value, translation)
        result[there] = re.sub(r"%(?!%|@|lld|\.\d+f|\d+\$)(?<!%%)", "%%", said)
    return result


def quoted(text): return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def strings(entries): return "/* From Translations by scripts/translations.py. Don't edit here. */\n" + "".join(
    f"{quoted(key)} = {quoted(entries[key])};\n" for key in sorted(entries))


def files(language, views):
    words = json.load(open(os.path.join(ROOT, f"Translations/{language}.json"), encoding="utf-8"))
    localizable = {}
    for key, text in words.items():
        if key in views: localizable.update(swiftui_entries(key, text))
    folder = f"App/{language}.lproj/"
    return {folder + "Localizable.strings": strings(localizable), folder + "Phrases.strings": strings({k: v for k, v in words.items() if k != v})}


def languages(): return sorted(os.path.basename(p)[:-5] for p in glob.glob(os.path.join(ROOT, "Translations/*.json")) if not p.endswith("names.json"))


def main():
    task = sys.argv[1] if len(sys.argv) > 1 else "list"
    views, phrases = used(); wanted = {**phrases, **views}
    for name in names(): wanted.setdefault(name, "Translations/names.json")
    if task == "texts": json.dump(wanted, sys.stdout, ensure_ascii=False, indent=0); return
    failed = False
    for language in ([sys.argv[2]] if task == "missing" else languages()):
        path = os.path.join(ROOT, f"Translations/{language}.json")
        words = json.load(open(path, encoding="utf-8")) if os.path.exists(path) else {}
        missing = [k for k in wanted if k not in words]
        if task == "missing": json.dump(missing, sys.stdout, ensure_ascii=False, indent=0); return
        lost = [k for k, v in words.items() if values(k) != values(v)]
        print(f"{language}: {len(words)} texts, {len(missing)} missing, {len([k for k in words if k not in wanted])} no longer used")
        for key in lost: failed = True; print(f"  values differ: {key!r} -> {words[key]!r}")
        if task == "list":
            for key in missing[:40]: print(f"  {wanted[key]}  {key!r}")
        for name, content in files(language, views).items():
            place = os.path.join(ROOT, name)
            if task == "write":
                os.makedirs(os.path.dirname(place), exist_ok=True); open(place, "w", encoding="utf-8").write(content)
            elif task == "check" and (not os.path.exists(place) or open(place, encoding="utf-8").read() != content):
                failed = True; print(f"  {name} is old: run python3 scripts/translations.py write")
    if failed: sys.exit(1)


if __name__ == "__main__": main()
