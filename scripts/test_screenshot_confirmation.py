from pathlib import Path
import json
root=Path(__file__).resolve().parents[1]
source=(root/"App/Platform/Capture/ScreenCaptureController.swift").read_text()
start=source.split("func start(",1)[1].split("private enum Confirmation",1)[0]
assert "switch confirm(part, language: language)" in start
assert "case .save: outcome = .success(part)" in start
assert "case .cancel: outcome = nil" in start and "case .retake: continue" in start
assert start.index("switch confirm(")<start.index("completion(outcome)")
assert "isBusy = false\n            completion(outcome)" in start
assert "alert.runModal()" in source and "alert.accessoryView = preview" in source
assert source.count("store.saveScreenshot(")==1 and "start(mode: mode, language: language)" in source
strings=json.loads((root/"App/Localization/Localizable.xcstrings").read_text())["strings"]
assert strings["settings.purchase.planTags"]["localizations"]["zh-Hans"]["stringUnit"]["value"]=="自定义标签"
for key in ("library.screenshot.confirmTitle","library.screenshot.confirmSave","library.screenshot.confirmHint","library.screenshot.retake"):
 assert set(strings[key]["localizations"])=={"en","zh-Hans","zh-Hant","ja","ko"}
print("PASS: all native screenshot modes share explicit preview confirmation before any save; localization complete")
