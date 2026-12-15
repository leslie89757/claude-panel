#!/usr/bin/env python3
"""Embed vm_query.py into a Swift source file before building."""
import pathlib

here = pathlib.Path(__file__).resolve().parent
src = (here / "vm_query.py").read_text()
assert '#"""' not in src and '"""#' not in src, "query helper contains Swift raw-string delimiters"
out = here / "Sources" / "ClaudePanel" / "VMQueryScript.swift"
out.write_text('let vmQueryPython = #"""\n' + src + '\n"""#\n')
print("wrote", out)
