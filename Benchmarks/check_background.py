"""Regression checks for the default CLI path. Deny subprocess creation even on failure."""
import contextlib
import io
import os
from pathlib import Path
import re
import subprocess
import sys
from unittest.mock import patch

import local_files


def invoke(*options):
    args = ["local_files.py", "--directory", "synthetic", *options]
    with patch.object(sys, "argv", args), contextlib.redirect_stderr(io.StringIO()):
        local_files.main()


def denied(call):
    try:
        call()
    except SystemExit as error:
        assert error.code
        return
    raise AssertionError("Foreground measurement must refuse to run")


def check_offscreen_tests(directory):
    # Catch accidental direct calls in XCTest code before the test runner starts.
    # Offscreen windows, local event queues and private pasteboards are allowed.
    foreground = re.compile(
        r"\b(?:makeKeyAndOrderFront|orderFront|orderFrontRegardless|makeKey|makeMain|showWindow|runModal)\s*\("
        r"|\b(?:NSApp|NSApplication\s*\.\s*shared|NSRunningApplication\s*\.\s*current)\s*\.\s*activate\s*\("
        r"|\b(?:NSPasteboard\s*\.\s*general|NSWorkspace\s*\.\s*shared)\b"
        r"|\b(?:CGEventPost(?:ToPid|ToPSN)?|CGWarpMouseCursorPosition|NSAppleScript|AXUIElementPerformAction)\b"
        r"|\.\s*post\s*\(\s*(?:tap|pid|toPid|tapProxy)\s*:"
        r"|\.\s*(?:order\s*\(\s*\.above|orderWindow\s*\(\s*\.above|performMiniaturize\s*\()"
    )
    for call in ("event.post(tap: .cghidEventTap)", "event.post( toPid: pid)", "CGEventPost(nil, event)",
                 "NSAppleScript(source: script)", "w.order(.above, relativeTo: 0)", "NSApp.activate()",
                 "window.makeKeyAndOrderFront(nil)", "NSPasteboard.general", "NSWorkspace.shared"):
        assert foreground.search(call), call
    for local in ("view.handle(event)", "NSEvent.keyEvent(with: .keyDown)", "NSApp.postEvent(event, atStart: true)",
                  "NotificationCenter.default.post(name: name, object: nil)", "NSPasteboard.withUniqueName()"):
        assert not foreground.search(local), local
    sources = list((directory.parent / "Tests").rglob("*.swift"))
    assert sources
    sources += [directory / "MenuStateProbe.swift", directory / "InterfaceMenuAX.swift"]
    for path in sources:
        match = foreground.search(path.read_text())
        if match:
            raise SystemExit(f"Desktop interaction in {path.name}: {match.group()}")


def verify():
    directory = Path(__file__).resolve().parent
    check_offscreen_tests(directory)
    startup = (directory.parent / "Sources/Leafglide/main.swift").read_text()
    assert "NSApp.activate(" not in startup and "ignoringOtherApps:" not in startup
    for source, launch in [(startup, "let application = NSApplication.shared"),
                           ((directory / "AXWindow.swift").read_text(), "try app.run()"),
                           ((directory / "QuickLookHost.swift").read_text(), "let app = NSApplication.shared")]:
        assert source.index('guard ProcessInfo.processInfo.environment["LEAF_ALLOW_FOREGROUND"] == "1"') < source.index(launch)
    interface = (directory / "InterfaceProbe.swift").read_text()
    assert interface.index('environment["LEAF_ALLOW_FOREGROUND"]') < interface.index("CGSessionCopyCurrentDictionary()")
    assert interface.index("if locked { exit(75) }") < interface.index("let application = NSApplication.shared")
    assert 'check(picked && confirmed)' in interface and 'app.open(doc, in: desk)' not in interface
    assert 'panel.ok(' not in interface and 'panel.sendEvent(event)' in interface
    assert interface.index('guard ready() else') < interface.index('panel.sendEvent(event)')
    assert 'throw Failure(code: 75)' in interface
    picker = (directory / "PickerAX.swift").read_text()
    assert picker.index('environment["LEAF_ALLOW_FOREGROUND"]') < picker.index('try child.run()')
    assert 'AXUIElementCreateApplication(child.processIdentifier)' in picker
    assert 'AXIsProcessTrusted()' in picker and 'if !ax { application.activate() }' in interface
    for forbidden in ('AXUIElementCreateSystemWide', 'AXIsProcessTrustedWithOptions', '.activate(', 'CGEvent'):
        assert forbidden not in picker
    records = (directory / 'picker-ax.txt').read_text().splitlines()
    assert len(records) == 14
    for index, folders in enumerate(['false', 'true']):
        n = index + 1
        assert set(records[index*7:index*7+7]) == {
            'PICKER [true, true, true, true]', 'PANEL_CONTENT false true true false false true true',
            'OPEN_PANEL true true false true', f'VERIFIED_DOCUMENTS {n} {folders}',
            'TABLE_COPY 2 SCROLLBAR 1', f'AX_SELECTION {n} 0', 'AX_OPEN 0'
        }
    menu = (directory / "MenuStateProbe.swift").read_text()
    assert menu.index('guard ProcessInfo.processInfo.environment["LEAF_MENU_AX"]') < menu.index('application.setActivationPolicy(.accessory)')
    for marker in ('.nonactivatingPanel', 'panel.alphaValue = 0', 'panel.ignoresMouseEvents = true',
                   '!application.isActive', '!panel.isKeyWindow', '!panel.isMainWindow'):
        assert marker in menu
    client = (directory / "InterfaceMenuAX.swift").read_text()
    assert 'AXUIElementCreateApplication(child.processIdentifier)' in client
    for forbidden in ('AXUIElementCreateSystemWide', 'AXIsProcessTrustedWithOptions', '.activate('):
        assert forbidden not in menu + client
    example = Path("synthetic/placeholder.md")
    with patch.dict(os.environ), patch.object(subprocess, "Popen", side_effect=AssertionError("Launch")), \
            patch.object(local_files, "candidates", return_value=[example]) as scan, \
            patch.object(local_files, "run", side_effect=AssertionError("Unexpected GUI path")) as window, \
            patch.object(local_files, "background", return_value=[]) as cli:
        os.environ.pop("LEAF_ALLOW_FOREGROUND", None)
        for flags in [("--window",), ("--hz", "60"), ("--profile",), ("--hold",)]:
            denied(lambda: invoke(*flags))
        scan.assert_not_called()
        invoke()
        cli.assert_called_once_with([("D01", example)], 1)
        cli.side_effect = TimeoutError
        try:
            invoke()
        except TimeoutError:
            pass
        else:
            raise AssertionError("Unexpected fallback on CLI timeout")
        window.assert_not_called()
    with patch.dict(os.environ), patch.object(subprocess, "Popen", side_effect=AssertionError("Launch")), \
            patch.object(local_files, "identity", side_effect=AssertionError("Unexpected file access")):
        os.environ.pop("LEAF_ALLOW_FOREGROUND", None)
        denied(lambda: list(local_files.run(example, False, 1)))
    print("Checked offscreen test sources, background selection, refusal before file access and no GUI fallback.")


if __name__ == "__main__":
    verify()
