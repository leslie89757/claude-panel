#!/usr/bin/env python3
"""Embed vm_pty_helper.py into a Swift source file before building."""
import pathlib

here = pathlib.Path(__file__).resolve().parent
src = (here / "vm_pty_helper.py").read_text()
assert '#"""' not in src and '"""#' not in src, "helper contains Swift raw-string delimiters"
out = here / "Sources" / "ClaudePanel" / "VMHelperScript.swift"
out.write_text('let vmHelperPython = #"""\n' + src + '\n"""#\n')
print("wrote", out)
