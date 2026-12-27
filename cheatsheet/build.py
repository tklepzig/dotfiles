#!/usr/bin/env python3
"""Render keybindings.toml to keybindings.pdf, or compare it to the configs.

  cheatsheet/build.py           write the PDF, warn when the sheet is out of date
  cheatsheet/build.py --check   only compare, exit 1 when the sheet is out of date
"""
import argparse
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
from collections import Counter
from html import escape
from itertools import chain
from pathlib import Path
from typing import NamedTuple

SHEET_DIR = Path(__file__).resolve().parent
REPO = SHEET_DIR.parent
SOURCE = SHEET_DIR / "keybindings.toml"
STYLE = SHEET_DIR / "style.css"
OUTPUT = SHEET_DIR / "keybindings.pdf"

CHROME_CANDIDATES = [
    "google-chrome-stable",
    "google-chrome",
    "chromium",
    "chromium-browser",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
]


class Binding(NamedTuple):
    app: str
    where: str  # tmux: key table; vim: "global", a filetype or the defining file's stem
    mode: str  # empty for tmux
    key: str

    def __str__(self):
        return " ".join(part for part in (self.app, self.where, self.mode, self.key) if part)


# --- Reading the configs ---

TMUX_BIND = re.compile(
    r"^\s*(?P<command>bind|unbind)(?:-key)?\s+"
    r"(?P<flags>(?:-[nr]+\s+|-[TN]\s+(?:\"[^\"]*\"|'[^']*'|\S+)\s+)*)"
    r"(?P<key>\S+)"
)


def tmux_table(flags):
    if table := re.search(r"-T\s+(\S+)", flags):
        return table[1]
    return "root" if re.search(r"-r?n", flags) else "prefix"


def tmux_key(key):
    if key.startswith("\\"):
        return key[1:]
    return key[1:-1] if re.fullmatch(r"(['\"]).+\1", key) else key


def tmux_bindings(path):
    lines = path.read_text().replace("\\\n", " ").splitlines()
    commands = [match for line in lines if (match := TMUX_BIND.match(line))]
    # A later unbind wins over an earlier bind and vice versa.
    final_command = {
        Binding("tmux", tmux_table(match["flags"]), "", tmux_key(match["key"])):
            match["command"]
        for match in commands
    }
    return [binding for binding, command in final_command.items() if command == "bind"]


VIM_MAP_COMMAND = re.compile(r"^\s*(?:autocmd\s+FileType\s+\S+\s+)?[nvxsoilct]?(?:nore)?map!?\s")
VIM_MAP = re.compile(
    r"^\s*(?:autocmd\s+FileType\s+(?P<filetype>\S+)\s+)?"
    r"(?P<mode>[nvxsoilct]?)(?:nore)?map(?P<bang>!?)\s*"
    r"(?P<arguments>(?:<(?:silent|expr|buffer|nowait|script|unique)>\s*)*)"
    r"(?P<key>\S+)\s*\S*"
)


def vim_modes(mode: str, bang: str) -> str:
    if bang:
        return "ic"
    # x is visual without select mode, a difference the sheet doesn't show
    return {"": "nvo", "x": "v"}.get(mode, mode)


def normalise_vim_key(key):
    return re.sub(r"<[^<>]+>", lambda special: special[0].lower(), key)


def vimscript_bindings(path):
    lines = [line for line in path.read_text().splitlines() if VIM_MAP_COMMAND.match(line)]
    matches = [match for line in lines if (match := VIM_MAP.match(line))]
    if unparsed := [line for line in lines if not VIM_MAP.match(line)]:
        sys.exit(f"Cannot parse mappings in {path}:\n" + "\n".join(unparsed))

    def scope(match):
        return match["filetype"] or (path.stem if "<buffer>" in match["arguments"] else "global")

    return [
        Binding("vim", scope(match), mode, normalise_vim_key(match["key"]))
        for match in matches
        for mode in vim_modes(match["mode"], match["bang"])
    ]


LUA_STRING_OR_BRACKET = re.compile(r"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'|[(){}]")


def lua_blocks(text, opening):
    """The text of every bracketed block whose opening matches the pattern."""

    def block_from(start):
        depth = 0
        for token in LUA_STRING_OR_BRACKET.finditer(text, start):
            depth += {"(": 1, "{": 1, ")": -1, "}": -1}.get(token[0], 0)
            if depth == 0:
                return text[start : token.end()]
        sys.exit(f"Unbalanced brackets after: {text[start:start + 60]}")

    return [block_from(match.end() - 1) for match in re.finditer(opening, text)]


def lua_bindings(path):
    text = re.sub(r"(^|\s)--(\s.*|$)", "", path.read_text(), flags=re.MULTILINE)

    def from_keymap_set(call):
        match = re.match(r"\(\s*\"(\w)\",\s*\"([^\"]+)\"", call)
        if not match:
            sys.exit(f"Cannot parse keymap.set in {path}:\n{call}")
        scope = path.stem if re.search(r"\bbuffer\s*=", call) else "global"
        return Binding("vim", scope, vim_modes(match[1], ""), normalise_vim_key(match[2]))

    def from_lazy_keys(block):
        if re.search(r"\bmode\s*=", block) or not re.match(r"\{\s*\{", block):
            sys.exit(f"Unsupported lazy.nvim keys in {path}, only normal-mode tables are:\n{block}")
        return [
            Binding("vim", "global", "n", normalise_vim_key(key))
            for key in re.findall(r"\{\s*\"([^\"]+)\"", block)
        ]

    def from_plugin_mappings(block):
        return [
            Binding("vim", path.stem, "n", normalise_vim_key(key))
            for key in re.findall(r"=\s*\"([^\"]+)\"", block)
        ]

    return [
        *map(from_keymap_set, lua_blocks(text, r"keymap\.set\(")),
        *chain.from_iterable(map(from_lazy_keys, lua_blocks(text, r"\bkeys\s*=\s*\{"))),
        *chain.from_iterable(map(from_plugin_mappings, lua_blocks(text, r"\bmappings\s*=\s*\{"))),
    ]


def configured_bindings():
    vim_files = sorted(path for path in (REPO / "vim").rglob("*") if path.is_file())
    return set(
        chain(
            *map(tmux_bindings, sorted((REPO / "tmux").glob("*.conf"))),
            *(vimscript_bindings(path) for path in vim_files if path.suffix == ".vim" or path.name == "vimrc"),
            *(lua_bindings(path) for path in vim_files if path.suffix == ".lua"),
        )
    )


# --- Reading the sheet ---

KEY_RANGE = re.compile(r"\{(\w)-(\w)\}")


def expand_range(key):
    match = KEY_RANGE.search(key)
    if not match:
        return [key]
    return [
        key.replace(match[0], chr(code))
        for code in range(ord(match[1]), ord(match[2]) + 1)
    ]


def entry_table(section, entry):
    return entry.get("table", section.get("table", "prefix"))


def entry_bindings(section, entry):
    keys = list(chain.from_iterable(map(expand_range, entry["keys"])))
    if section["app"] == "tmux":
        return [Binding("tmux", entry_table(section, entry), "", key) for key in keys]
    return [
        Binding("vim", entry.get("scope", section.get("scope", "global")), mode, normalise_vim_key(key))
        for key in keys
        for mode in entry.get("modes", "n")
    ]


def drift(sections):
    documented = Counter(
        chain.from_iterable(
            entry_bindings(section, entry) for section in sections for entry in section["entries"]
        )
    )
    configured = configured_bindings()
    problems = {
        "Bound, but missing from the sheet": configured - documented.keys(),
        "On the sheet, but no longer bound": documented.keys() - configured,
        "On the sheet more than once": {binding for binding, count in documented.items() if count > 1},
    }
    return [
        f"{title}:\n" + "\n".join(f"  {binding}" for binding in sorted(bindings))
        for title, bindings in problems.items()
        if bindings
    ]


# --- Rendering ---

MODE_NAMES = {"n": "normal", "v": "visual", "i": "insert", "o": "operator", "t": "terminal", "c": "command"}


def mode_label(modes):
    if modes == "n":
        return ""
    if modes == "nv":
        return "+ visual"
    return ", ".join(MODE_NAMES[mode] for mode in modes)


def key_chips(key):
    readable = KEY_RANGE.sub(r"\1–\2", key)
    parts = re.findall(r"<[^<>]+>|(?:(?!<[^<>]+>).)+", readable)
    names = ["␣" if part.lower() == "<leader>" else re.sub(r"^<(.+)>$", r"\1", part) for part in parts]
    return "".join(f"<kbd>{escape(name)}</kbd>" for name in names)


def render_entry(section, entry):
    is_tmux = section["app"] == "tmux"
    needs_prefix = is_tmux and entry_table(section, entry) == "prefix"
    prefix = '<kbd class="prefix">C-a</kbd>' if needs_prefix else ""
    # tmux keys are literal: its < and > are not vim's <special> notation
    chips = (
        [f"<kbd>{escape(KEY_RANGE.sub(r'\1–\2', key))}</kbd>" for key in entry["keys"]]
        if is_tmux
        else [key_chips(key) for key in entry["keys"]]
    )
    label = "" if is_tmux else mode_label(entry.get("modes", "n"))
    tag = f' <span class="modes">{label}</span>' if label else ""
    alternatives = '<span class="or">/</span>'.join(f'<span class="key">{chip}</span>' for chip in chips)
    return f"<dt>{prefix}{alternatives}</dt><dd>{escape(entry['does'])}{tag}</dd>"


def render_section(section):
    note = f'<p class="note">{escape(section["note"])}</p>' if "note" in section else ""
    entries = "".join(render_entry(section, entry) for entry in section["entries"])
    return f'<section><h2>{escape(section["title"])}</h2>{note}<dl>{entries}</dl></section>'


def render_sheet(sheet, sections):
    body = "".join(
        render_section(section)
        for section in sections
        if section["app"] == sheet["app"] and not section.get("hidden")
    )
    return (
        f'<article><header><h1>{escape(sheet["title"])}</h1><p>{escape(sheet["legend"])}</p></header>'
        f'<div class="columns">{body}</div></article>'
    )


def render_html(source):
    sheets = "".join(render_sheet(sheet, source["section"]) for sheet in source["sheet"])
    return (
        '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Key bindings</title>'
        f"<style>{STYLE.read_text()}</style></head><body>{sheets}</body></html>"
    )


def write_pdf(html):
    chrome = next(filter(None, map(shutil.which, CHROME_CANDIDATES)), None)
    if not chrome:
        sys.exit("Chrome or Chromium is needed to write the PDF, none found.")

    with tempfile.TemporaryDirectory() as work_dir:
        page = Path(work_dir) / "keybindings.html"
        printed = Path(work_dir) / "keybindings.pdf"
        page.write_text(html)
        result = subprocess.run(
            [
                chrome,
                "--headless",
                "--disable-gpu",
                "--no-pdf-header-footer",
                f"--user-data-dir={work_dir}/profile",
                f"--print-to-pdf={printed}",
                page.as_uri(),
            ],
            capture_output=True,
            text=True,
            timeout=60,
        )
        if result.returncode != 0 or not printed.exists():
            sys.exit(f"Chrome could not write the PDF:\n{result.stderr}")
        shutil.copyfile(printed, OUTPUT)


def main():
    parser = argparse.ArgumentParser(description="Build the key binding cheatsheet.")
    parser.add_argument("--check", action="store_true", help="only compare the sheet to the configs")
    arguments = parser.parse_args()

    source = tomllib.loads(SOURCE.read_text())
    problems = drift(source["section"])
    if problems:
        print("\n".join(problems), file=sys.stderr)

    if arguments.check:
        if not problems:
            print("The cheatsheet matches the configs.")
        sys.exit(1 if problems else 0)

    write_pdf(render_html(source))
    print(f"Wrote {OUTPUT}")


if __name__ == "__main__":
    main()
