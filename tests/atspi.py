"""Exercise the running explorer through the desktop accessibility bus."""

import subprocess
import time

import pyatspi as spi
from gi.repository import GLib


def wait(check, description):
    until = time.monotonic() + 8
    while time.monotonic() < until:
        while GLib.MainContext.default().iteration(False):
            pass
        try:
            result = check()
        except GLib.GError as error:
            # A popup can disappear between enumerating its children and reading a name.
            if "does not exist" not in str(error):
                raise
            result = None
        if result:
            return result
        time.sleep(0.02)
    raise AssertionError(description)


def find(parent, name):
    return next((child for child in parent if child and child.name == name), None)


def state(node, flag):
    return node.getState().contains(flag)


def activate(node):
    action = node.queryAction()
    assert action.getName(0) == "activate" and action.doAction(0)


app = wait(lambda: find(spi.Registry.getDesktop(0), "ChezUI"), "application registration")
window = wait(lambda: find(app, "Component explorer"), "window registration")
catalog = find(window, "Components")
assert catalog
events = []


def record(event):
    events.append((event.type, event.source.name, event.detail1))


spi.Registry.registerEventListener(record, "object:state-changed:focused", "object:state-changed:checked")
wid = subprocess.check_output(["xdotool", "search", "--name", "ChezUI / Component explorer"], text=True).splitlines()[-1]
subprocess.run(["xdotool", "windowfocus", "--sync", wid], check=True)


def specimen(page, name, role):
    activate(find(catalog, page))
    node = wait(lambda: find(window, name), name)
    assert node.getRole() == role, node.getRoleName()
    return node


button = specimen("Button", "Add marker", spi.ROLE_PUSH_BUTTON)
activate(button)
wait(lambda: state(button, spi.STATE_FOCUSED), "button focus")
print("Add marker: push button, enabled, focused after AT-SPI activation")
assert state(button, spi.STATE_ENABLED)

toggle = specimen("Toggle", "Bold", spi.ROLE_TOGGLE_BUTTON)
assert not state(toggle, spi.STATE_CHECKED)
activate(toggle)
wait(lambda: state(toggle, spi.STATE_FOCUSED) and state(toggle, spi.STATE_CHECKED), "Bold on")
subprocess.run(["xdotool", "key", "space"], check=True)
wait(lambda: not state(toggle, spi.STATE_CHECKED), "Bold off after keyboard activation")
print("Bold: toggle button, focused, checked false → true → false")

group = specimen("Toggle group", "Alignment", spi.ROLE_GROUPING)
assert [child.name for child in group] == ["Left", "Center", "Right"]
left, center, right = list(group)
assert state(left, spi.STATE_CHECKED)
activate(center)
wait(lambda: state(center, spi.STATE_FOCUSED) and state(center, spi.STATE_CHECKED), "center selected")
assert not state(left, spi.STATE_CHECKED)
subprocess.run(["xdotool", "key", "Right"], check=True)
wait(lambda: state(right, spi.STATE_FOCUSED), "arrow moves focus to Right")
assert state(center, spi.STATE_CHECKED) and not state(right, spi.STATE_CHECKED)
subprocess.run(["xdotool", "key", "space"], check=True)
wait(lambda: state(right, spi.STATE_CHECKED) and not state(center, spi.STATE_CHECKED), "right selected")
for expected in [
    ("object:state-changed:focused", "Add marker", 1),
    ("object:state-changed:checked", "Bold", 1),
    ("object:state-changed:checked", "Bold", 0),
    ("object:state-changed:focused", "Right", 1),
    ("object:state-changed:checked", "Right", 1),
]:
    wait(lambda: expected in events, f"missing {expected}; received {events}")
print("Alignment: grouping, three toggle buttons; focus and selection independently verified")
print("PASS: external AT-SPI client received focus and checked-change events")
spi.Registry.deregisterEventListener(record, "object:state-changed:focused", "object:state-changed:checked")


def group_options(page, name, role):
    group = specimen(page, name, spi.ROLE_GROUPING)
    first, disabled, last = list(group)
    assert all(item.getRole() == role for item in group)
    assert not state(disabled, spi.STATE_ENABLED)
    assert not state(disabled, spi.STATE_FOCUSABLE)
    assert disabled.queryAction().nActions == 0
    assert not state(disabled, spi.STATE_CHECKED)
    return first, last


full, half = group_options("Radio group", "Playback quality", spi.ROLE_RADIO_BUTTON)
activate(full)
subprocess.run(["xdotool", "key", "Down"], check=True)
wait(lambda: state(half, spi.STATE_FOCUSED) and state(half, spi.STATE_CHECKED), "radio arrows select")
assert not state(full, spi.STATE_CHECKED)
activate(half)
assert state(half, spi.STATE_CHECKED)
subprocess.run(["xdotool", "key", "Down"], check=True)
wait(lambda: state(full, spi.STATE_FOCUSED) and state(full, spi.STATE_CHECKED), "radio wraps")
assert not state(half, spi.STATE_CHECKED)
print("Playback quality: radio buttons; arrows select exactly one, skip Proxy media, and wrap")

margins, grid = group_options("Checkbox group", "Viewer overlays", spi.ROLE_CHECK_BOX)
subprocess.run(["xdotool", "key", "Tab", "Tab"], check=True)
wait(lambda: state(grid, spi.STATE_FOCUSED), "Tab skips disabled checkbox")
assert state(margins, spi.STATE_CHECKED) and not state(grid, spi.STATE_CHECKED)
subprocess.run(["xdotool", "key", "space"], check=True)
wait(lambda: state(grid, spi.STATE_CHECKED), "second checkbox selected")
assert state(margins, spi.STATE_CHECKED)
subprocess.run(["xdotool", "key", "shift+Tab", "space"], check=True)
wait(lambda: state(margins, spi.STATE_FOCUSED) and not state(margins, spi.STATE_CHECKED), "first checkbox cleared")
assert state(grid, spi.STATE_CHECKED)
print("Viewer overlays: independent checkboxes; Tab and Shift+Tab skip Tracking points")

slider = specimen("Slider", "Clip opacity", spi.ROLE_SLIDER)
value = slider.queryValue()
assert (value.minimumValue, value.maximumValue, value.minimumIncrement, value.currentValue) == (0, 100, 5, 65)
subprocess.run(["xdotool", "key", "Tab", "Right"], check=True)
wait(lambda: state(slider, spi.STATE_FOCUSED) and value.currentValue == 70, "slider keyboard step")
subprocess.run(["xdotool", "key", "Home"], check=True)
wait(lambda: value.currentValue == 0, "slider Home")
subprocess.run(["xdotool", "mousemove", "--window", wid, "270", "263", "mousedown", "1",
                "mousemove", "--window", wid, "542", "263"], check=True)
wait(lambda: value.currentValue == 50, "slider midpoint while dragging")
subprocess.run(["xdotool", "mousemove", "--window", wid, "875", "275"], check=True)
wait(lambda: value.currentValue == 100, "captured drag clamped at maximum")
subprocess.run(["xdotool", "mouseup", "1"], check=True)
value.currentValue = 42
wait(lambda: value.currentValue == 40, "external value assignment snaps to step")
print("Clip opacity: slider 0–100, step 5; keyboard 65→70→0, drag 0→50→100, AT-SPI 42→40")

wheel = specimen("Color wheel", "Shadows", spi.ROLE_GROUPING)
hue = find(wheel, "Shadows hue").queryValue()
amount = find(wheel, "Shadows amount").queryValue()
assert (hue.maximumValue, amount.maximumValue) == (360, 100)
assert amount.currentValue == 36 and hue.currentValue == 326, (amount.currentValue, hue.currentValue)
subprocess.run(["xdotool", "key", "Tab", "Home"], check=True)
wait(lambda: find(wheel, "Shadows amount").queryValue().currentValue == 0, "Home centers the wheel")
subprocess.run(["xdotool", "key", "Up", "Up"], check=True)
wait(lambda: find(wheel, "Shadows hue").queryValue().currentValue == 90 and find(wheel, "Shadows amount").queryValue().currentValue == 10, "arrows move the puck")
print("Color wheel: hue and amount sliders follow the keyboard")
curve = specimen("Curve editor", "Contrast curve", spi.ROLE_SLIDER)
assert curve.queryValue().currentValue == 0
subprocess.run(["xdotool", "key", "Tab", "Next"], check=True)
wait(lambda: curve.queryValue().currentValue == 18, "Page Down chooses the next point")
subprocess.run(["xdotool", "key", "Up", "Up"], check=True)
wait(lambda: curve.queryValue().currentValue == 20, "arrows raise the chosen point")
print("Curve editor: the keyboard chooses points and moves them")

meter = specimen("Meter", "Cache usage", spi.ROLE_LEVEL_BAR)
level = meter.queryValue()
assert (level.minimumValue, level.maximumValue, level.currentValue) == (0, 100, 72)
assert not state(meter, spi.STATE_FOCUSABLE)
level.currentValue = 10
assert level.currentValue == 72
print("Cache usage: level bar, 72 of 100; read-only and excluded from keyboard focus")

spi.Registry.registerEventListener(record, "object:state-changed:expanded")
for page, header_name, content_name in [
    ("Accordion", "Video", "Include video"),
    ("Collapsible", "Clip metadata", "Show timecode"),
]:
    panel = specimen(page, page, spi.ROLE_GROUPING)
    header = find(panel, header_name)
    assert state(header, spi.STATE_EXPANDABLE) and not state(header, spi.STATE_EXPANDED)
    subprocess.run(["xdotool", "key", "Tab", "Return"], check=True)
    content = wait(lambda: find(header, content_name), "expanded body published")
    wait(lambda: state(header, spi.STATE_EXPANDED), "header expanded")
    subprocess.run(["xdotool", "key", "Tab"], check=True)
    wait(lambda: state(content, spi.STATE_FOCUSED), "focus moved into body")
    subprocess.run(["xdotool", "key", "Escape"], check=True)
    wait(lambda: not state(header, spi.STATE_EXPANDED) and state(header, spi.STATE_FOCUSED), "focus restored after collapse")
    assert find(header, content_name) is None
    for flag in [1, 0]:
        wait(lambda: ("object:state-changed:expanded", header_name, flag) in events, "expanded event")
    print(f"{page}: Enter opens, Tab focuses {content_name}, Escape removes body and restores focus to {header_name}; expanded events 1→0")
    if page == "Accordion":
        subprocess.run(["xdotool", "key", "space", "Down", "space"], check=True)
        audio = find(panel, "Audio")
        wait(lambda: state(audio, spi.STATE_EXPANDED) and not state(header, spi.STATE_EXPANDED), "single-open accordion")
        assert state(audio, spi.STATE_FOCUSED)
spi.Registry.deregisterEventListener(record, "object:state-changed:expanded")

strip = specimen("Tabs", "Clip inspector", spi.ROLE_PAGE_TAB_LIST)
video, audio, metadata = list(strip)
assert all(tab.getRole() == spi.ROLE_PAGE_TAB for tab in strip)
assert state(video, spi.STATE_SELECTED)
spi.Registry.registerEventListener(record, "object:state-changed:selected")
subprocess.run(["xdotool", "key", "Tab", "Right"], check=True)
wait(lambda: state(audio, spi.STATE_SELECTED) and state(audio, spi.STATE_FOCUSED), "Audio selected and focused")
assert not state(video, spi.STATE_SELECTED) and find(window, "Video") is None
panel = wait(lambda: find(window, "Audio"), "Audio panel visible")
assert panel.getRole() == spi.ROLE_PANEL and find(panel, "48,000 Hz")
assert any(rel.getRelationType() == spi.RELATION_LABELLED_BY and rel.getTarget(0) == audio
           for rel in panel.getRelationSet())
subprocess.run(["xdotool", "key", "Tab"], check=True)
wait(lambda: state(panel, spi.STATE_FOCUSED), "Tab enters selected panel")
subprocess.run(["xdotool", "key", "shift+Tab", "End"], check=True)
wait(lambda: state(metadata, spi.STATE_SELECTED) and state(metadata, spi.STATE_FOCUSED), "End selects last tab")
subprocess.run(["xdotool", "key", "Right"], check=True)
wait(lambda: state(video, spi.STATE_SELECTED) and state(video, spi.STATE_FOCUSED), "Right wraps to Video")
wait(lambda: ("object:state-changed:selected", "Audio", 1) in events, "selected event")
spi.Registry.deregisterEventListener(record, "object:state-changed:selected")
print("Clip inspector: page tab list / page tabs; Right selects Audio and replaces Video panel; Tab focuses labelled Audio panel; End and wrap verified")

for page, name in [("Input", "Sequence name"), ("Label", "Clip name")]:
    field = specimen(page, page, spi.ROLE_GROUPING)
    label, entry = list(field)
    assert label.name == entry.name == name
    assert label.getRole() == spi.ROLE_LABEL and entry.getRole() == spi.ROLE_ENTRY
    assert any(r.getRelationType() == spi.RELATION_LABEL_FOR and r.getTarget(0) == entry for r in label.getRelationSet())
    assert any(r.getRelationType() == spi.RELATION_LABELLED_BY and r.getTarget(0) == label for r in entry.getRelationSet())
    subprocess.run(["xdotool", "mousemove", "--window", wid, "290", "213", "click", "1"], check=True)
    wait(lambda: state(entry, spi.STATE_FOCUSED), "label click focuses entry")
    text = entry.queryText()
    if page == "Input":
        subprocess.run(["xdotool", "key", "End", "type", " 01"], check=True)
        wait(lambda: text.getText(0, -1) == "Rough cut 01", "SDL text commit")
        subprocess.run(["xdotool", "key", "Left", "BackSpace"], check=True)
        wait(lambda: text.getText(0, -1) == "Rough cut 1" and text.caretOffset == 10, "edit at caret")
        subprocess.run(["xdotool", "key", "Home", "Delete", "Right"], check=True)
        wait(lambda: text.getText(0, -1) == "ough cut 1" and text.caretOffset == 1, "Home/Delete/Right")
    print(f"{page}: {name} LABEL_FOR ↔ LABELLED_BY; external text={text.getText(0, -1)!r}, caret={text.caretOffset}")

notes = specimen("Textarea", "Textarea", spi.ROLE_GROUPING)
label, entry = list(notes)
assert entry.name == label.name == "Edit notes"
wait(lambda: state(entry, spi.STATE_MULTI_LINE), "multiline entry state")
assert not state(entry, spi.STATE_SINGLE_LINE)
text = entry.queryText()
original = text.getText(0, -1)
assert original == "Hold on the wide shot.\nCut to the interview."
subprocess.run(["xdotool", "key", "Tab", "Return", "type", "Mix"], check=True)
wait(lambda: text.getText(0, -1) == original + "\nMix", "newline and text entered")
subprocess.run(["xdotool", "key", "Home", "Right", "Up"], check=True)
wait(lambda: text.caretOffset == len("Hold on the wide shot.\nC"), "up into previous line")
subprocess.run(["xdotool", "key", "Down"], check=True)
wait(lambda: text.caretOffset == len(original) + 2, "down restores horizontal position")
subprocess.run(["xdotool", "key", "Home", "BackSpace"], check=True)
wait(lambda: text.getText(0, -1) == original + "Mix", "backspace merges adjacent lines")
print("Edit notes: multiline entry; Return inserted LF, Up/Down preserved column, Backspace joined lines; AT-SPI text and caret verified")

group = specimen("Number field", "Number field", spi.ROLE_GROUPING)
spin = next(child for child in group if child.getRole() == spi.ROLE_SPIN_BUTTON)
assert spin.name == "Frame offset"
number = spin.queryValue()
assert (number.minimumValue, number.maximumValue, number.minimumIncrement, number.currentValue) == (-120, 120, 2, 12)
subprocess.run(["xdotool", "key", "Tab", "End", "BackSpace", "BackSpace", "type", "--", "-14"], check=True)
subprocess.run(["xdotool", "key", "Return"], check=True)
wait(lambda: state(spin, spi.STATE_FOCUSED) and number.currentValue == -14, "signed typed value")
subprocess.run(["xdotool", "key", "Up", "Up", "Down"], check=True)
wait(lambda: number.currentValue == -12, "keyboard step")
activate(find(group, "Increase frame offset"))
wait(lambda: number.currentValue == -10, "stepper action")
subprocess.run(["xdotool", "key", "End", "BackSpace", "BackSpace", "BackSpace", "type", "999"], check=True)
subprocess.run(["xdotool", "key", "Tab"], check=True)
wait(lambda: number.currentValue == 120 and not state(spin, spi.STATE_FOCUSED), "clamp on blur")
wait(lambda: not state(find(group, "Increase frame offset"), spi.STATE_ENABLED), "increment disabled at maximum")
number.currentValue = -999
wait(lambda: number.currentValue == -120, "AT-SPI assignment clamps")
assert not state(find(group, "Decrease frame offset"), spi.STATE_ENABLED)
print("Frame offset: spin button, −120…120, step 2; typed −14, keyboard → −12, increment → −10; 999 → 120, external −999 → −120")

group = specimen("Input group", "Input group", spi.ROLE_GROUPING)
label, entry, clear = list(group)
assert (label.getRole(), entry.getRole(), clear.getRole()) == (spi.ROLE_LABEL, spi.ROLE_ENTRY, spi.ROLE_PUSH_BUTTON)
assert entry.name == label.name == "Filter clips" and clear.name == "Clear"
assert any(r.getRelationType() == spi.RELATION_LABELLED_BY and r.getTarget(0) == label for r in entry.getRelationSet())
text = entry.queryText()
subprocess.run(["xdotool", "key", "Tab", "End", "type", " B"], check=True)
wait(lambda: state(entry, spi.STATE_FOCUSED) and text.getText(0, -1) == "Interview B", "group editor accepts text")
subprocess.run(["xdotool", "key", "Tab"], check=True)
wait(lambda: state(clear, spi.STATE_FOCUSED) and not state(entry, spi.STATE_FOCUSED), "entry to action")
subprocess.run(["xdotool", "key", "Tab", "shift+Tab"], check=True)
wait(lambda: state(clear, spi.STATE_FOCUSED), "backwards entry into group")
subprocess.run(["xdotool", "key", "shift+Tab"], check=True)
wait(lambda: state(entry, spi.STATE_FOCUSED), "action to editor")
subprocess.run(["xdotool", "key", "Tab", "space"], check=True)
wait(lambda: text.getText(0, -1) == "" and state(entry, spi.STATE_FOCUSED), "Space clears and returns focus")
subprocess.run(["xdotool", "type", "B-roll"], check=True)
wait(lambda: text.getText(0, -1) == "B-roll", "editor active after clear")
activate(clear)
wait(lambda: text.getText(0, -1) == "" and state(entry, spi.STATE_FOCUSED), "AT-SPI Clear")
print("Filter clips: labelled entry → Clear button; Shift+Tab reverses order; Space and AT-SPI activation clear the text and return focus to the editor")

field = specimen("Field", "Field", spi.ROLE_GROUPING)
label, entry, message = list(field)
assert label.name == entry.name == "Export name"
assert state(entry, spi.STATE_REQUIRED) and not state(entry, spi.STATE_INVALID_ENTRY)
assert entry.description == message.name == "Leave off the file extension."
assert any(r.getRelationType() == spi.RELATION_DESCRIBED_BY and r.getTarget(0) == message for r in entry.getRelationSet())
subprocess.run(["xdotool", "key", "Tab"], check=True)
wait(lambda: state(entry, spi.STATE_FOCUSED), "required field receives focus")
subprocess.run(["xdotool", "key", "Return"], check=True)
wait(lambda: state(entry, spi.STATE_INVALID_ENTRY) and entry.description == "Enter a name for this export.", "required error description")
assert message.name == entry.description and state(entry, spi.STATE_FOCUSED)
subprocess.run(["xdotool", "type", "Interview"], check=True)
wait(lambda: not state(entry, spi.STATE_INVALID_ENTRY) and entry.description == "Leave off the file extension.", "error clears after correction")
assert state(entry, spi.STATE_REQUIRED)
subprocess.run(["xdotool", "key", "End", *(["BackSpace"] * 9), "Tab"], check=True)
wait(lambda: state(entry, spi.STATE_INVALID_ENTRY) and not state(entry, spi.STATE_FOCUSED), "invalid field releases focus on Tab")
subprocess.run(["xdotool", "key", "shift+Tab"], check=True)
wait(lambda: state(entry, spi.STATE_FOCUSED), "keyboard returns to invalid field")
print("Export name: required before interaction; Enter marks invalid and exposes error via DESCRIBED_BY; correction restores hint; Tab and Shift+Tab leave and return")

credits = specimen("Fieldset", "Clip credits", spi.ROLE_GROUPING)
assert not state(credits, spi.STATE_FOCUSABLE)
director_label, director, editor_label, editor = list(credits)
for label, entry, name in [(director_label, director, "Director"), (editor_label, editor, "Editor")]:
    assert label.getRole() == spi.ROLE_LABEL and entry.getRole() == spi.ROLE_ENTRY
    assert entry.name == label.name == name
    assert any(r.getRelationType() == spi.RELATION_LABELLED_BY and r.getTarget(0) == label for r in entry.getRelationSet())
for key, target, other in [("Tab", director, editor), ("Tab", editor, director)]:
    subprocess.run(["xdotool", "key", key], check=True)
    wait(lambda: state(target, spi.STATE_FOCUSED) and not state(other, spi.STATE_FOCUSED), target.name)
subprocess.run(["xdotool", "key", "End", "type", " Jr"], check=True)
wait(lambda: editor.queryText().getText(0, -1) == "Alex Reed Jr", "edit the second field")
assert director.queryText().getText(0, -1) == "Maya Chen"
subprocess.run(["xdotool", "key", "Tab"], check=True)
wait(lambda: not state(editor, spi.STATE_FOCUSED) and not state(director, spi.STATE_FOCUSED), "Tab leaves fieldset")
for target in [editor, director]:
    subprocess.run(["xdotool", "key", "shift+Tab"], check=True)
    wait(lambda: state(target, spi.STATE_FOCUSED), "reverse traversal: " + target.name)
print("Clip credits: non-focusable grouping with labelled Director and Editor entries; Tab visits both then exits, Shift+Tab returns in reverse, values independent")

form = specimen("Form", "Create preset", spi.ROLE_FORM)
fieldset = find(form, "Export preset")
entries = [child for child in fieldset if child.getRole() == spi.ROLE_ENTRY]
name, fmt = entries
assert [entry.name for entry in entries] == ["Preset name", "File format"]
assert all(state(entry, spi.STATE_REQUIRED) for entry in entries)
submit = find(form, "Create preset")
assert submit.getRole() == spi.ROLE_PUSH_BUTTON
subprocess.run(["xdotool", "key", "Tab", "Tab", "Tab"], check=True)
wait(lambda: state(submit, spi.STATE_FOCUSED), "Tab reaches submit")
subprocess.run(["xdotool", "key", "space"], check=True)
wait(lambda: state(name, spi.STATE_FOCUSED) and all(state(e, spi.STATE_INVALID_ENTRY) for e in entries), "failed submit focuses first invalid field")
for entry, error in [(name, "Name this preset."), (fmt, "Enter a file format.")]:
    assert entry.description == error
    assert any(r.getRelationType() == spi.RELATION_DESCRIBED_BY and r.getTarget(0).name == error for r in entry.getRelationSet())
assert find(form, "Preset created") is None
subprocess.run(["xdotool", "type", "Review copy"], check=True)
subprocess.run(["xdotool", "key", "Return"], check=True)
wait(lambda: state(fmt, spi.STATE_FOCUSED) and not state(name, spi.STATE_INVALID_ENTRY), "Enter focuses remaining invalid field")
subprocess.run(["xdotool", "type", "mp4"], check=True)
subprocess.run(["xdotool", "key", "Return"], check=True)
wait(lambda: find(form, "Preset created") and not state(fmt, spi.STATE_INVALID_ENTRY), "valid keyboard submission")
assert [e.queryText().getText(0, -1) for e in entries] == ["Review copy", "mp4"]
print("Create preset: Space submits from button; focus moves to Preset name then File format; both errors linked via DESCRIBED_BY; Enter submits Review copy / mp4")

combo = specimen("Select", "Preview resolution", spi.ROLE_COMBO_BOX)
assert combo.description == "Full" and state(combo, spi.STATE_EXPANDABLE)
subprocess.run(["xdotool", "key", "Tab", "space"], check=True)
options = wait(lambda: find(combo, "Resolution options"), "Space opens select")
assert options.getRole() == spi.ROLE_LIST_BOX and state(combo, spi.STATE_EXPANDED)
full, proxy, half, quarter = list(options)
assert all(item.getRole() == spi.ROLE_LIST_ITEM for item in options)
assert not state(proxy, spi.STATE_ENABLED) and state(full, spi.STATE_SELECTED)
subprocess.run(["xdotool", "key", "Down"], check=True)
wait(lambda: state(half, spi.STATE_FOCUSED), "Down skips disabled Proxy")
assert state(full, spi.STATE_SELECTED) and not state(half, spi.STATE_SELECTED)
subprocess.run(["xdotool", "key", "Escape"], check=True)
wait(lambda: state(combo, spi.STATE_FOCUSED) and not state(combo, spi.STATE_EXPANDED), "Escape restores trigger focus")
assert combo.description == "Full" and combo.childCount == 0
subprocess.run(["xdotool", "key", "Return", "End", "Return"], check=True)
wait(lambda: combo.description == "Quarter" and state(combo, spi.STATE_FOCUSED), "Enter commits Quarter")
activate(combo)
options = wait(lambda: find(combo, "Resolution options"), "AT-SPI opens select")
assert state(find(options, "Quarter"), spi.STATE_SELECTED)
activate(find(options, "Half"))
wait(lambda: combo.description == "Half" and combo.childCount == 0 and state(combo, spi.STATE_FOCUSED), "AT-SPI commits Half")
print("Preview resolution: Space opens list box; Down skips disabled Proxy without selecting; Escape retains Full and restores focus; Enter commits Quarter; AT-SPI selects Half")

clip = specimen("Combobox", "Source clip", spi.ROLE_COMBO_BOX)
assert state(clip, spi.STATE_EDITABLE) and clip.queryText().getText(0, -1) == "Wide shot"
subprocess.run(["xdotool", "key", "Tab", "type", "INTER"], check=True)
def matching():
    results = find(clip, "Matching clips")
    return [child.name for child in results] if results else []
wait(lambda: matching() == ["Interview A", "Interview B"] and clip.queryText().getText(0, -1) == "INTER", "case-insensitive live filtering")
subprocess.run(["xdotool", "key", "Down"], check=True)
wait(lambda: state(find(find(clip, "Matching clips"), "Interview B"), spi.STATE_FOCUSED), "second filtered result focused")
subprocess.run(["xdotool", "key", "Return"], check=True)
wait(lambda: clip.childCount == 0 and clip.queryText().getText(0, -1) == "Interview B" and state(clip, spi.STATE_FOCUSED), "commit filtered result and restore editor focus")
subprocess.run(["xdotool", "type", "cut"], check=True)
wait(lambda: matching() == ["Cutaway"], "new query independent of prior selection")
subprocess.run(["xdotool", "key", "Escape"], check=True)
wait(lambda: not state(clip, spi.STATE_EXPANDED) and state(clip, spi.STATE_FOCUSED) and clip.queryText().getText(0, -1) == "Interview B", "cancel restores committed text")
subprocess.run(["xdotool", "type", "xyz"], check=True)
wait(lambda: matching() == ["No matches"], "empty result exposed")
subprocess.run(["xdotool", "key", "Return", "Escape"], check=True)
wait(lambda: clip.description == "Interview B" and clip.childCount == 0, "empty result cannot commit")
print("Source clip: INTER → Interview A/B; Down + Enter commits Interview B; Escape discards cut and restores editor focus; no matches cannot commit")

marker = specimen("Autocomplete", "Marker label", spi.ROLE_COMBO_BOX)
text = marker.queryText()
subprocess.run(["xdotool", "key", "Tab", "type", "SCENE"], check=True)
def suggestions():
    popup = find(marker, "Suggested labels")
    return [child.name for child in popup] if popup else []
wait(lambda: suggestions() == ["Scene change", "Scene end"] and text.getText(0, -1) == "SCENE", "filter marker suggestions")
subprocess.run(["xdotool", "key", "Down", "Down"], check=True)
wait(lambda: state(find(find(marker, "Suggested labels"), "Scene end"), spi.STATE_FOCUSED), "navigate to Scene end")
assert text.getText(0, -1) == "SCENE"
subprocess.run(["xdotool", "key", "Escape"], check=True)
wait(lambda: marker.childCount == 0 and state(marker, spi.STATE_FOCUSED) and text.getText(0, -1) == "SCENE", "Escape preserves exact query")
subprocess.run(["xdotool", "key", "Down", "Down", "Return"], check=True)
wait(lambda: text.getText(0, -1) == "Scene end" and marker.childCount == 0 and state(marker, spi.STATE_FOCUSED), "accept highlighted suggestion")
subprocess.run(["xdotool", "type", " at sunset"], check=True)
wait(lambda: suggestions() == ["No matches"], "custom label has no suggestions")
subprocess.run(["xdotool", "key", "Return", "Tab", "shift+Tab"], check=True)
wait(lambda: marker.childCount == 0 and state(marker, spi.STATE_FOCUSED) and text.getText(0, -1) == "Scene end at sunset", "free text survives Enter and blur")
print("Marker label: arrows focus suggestions without replacing SCENE; Escape preserves query; Enter accepts Scene end; unmatched free text survives blur and refocus")

trigger = specimen("Dialog", "Edit settings", spi.ROLE_PUSH_BUTTON)
subprocess.run(["xdotool", "key", "Tab", "Return"], check=True)
dialog = wait(lambda: find(window, "Viewer settings"), "Enter opens dialog")
assert dialog.getRole() == spi.ROLE_DIALOG and state(dialog, spi.STATE_MODAL)
margins, done = list(dialog)
wait(lambda: state(margins, spi.STATE_FOCUSED), "initial dialog focus")
assert not state(trigger, spi.STATE_ENABLED) and not state(find(catalog, "Button"), spi.STATE_ENABLED)
assert find(catalog, "Button").queryAction().nActions == 0
for key, target in [("Tab", done), ("Tab", margins), ("shift+Tab", done), ("shift+Tab", margins)]:
    subprocess.run(["xdotool", "key", key], check=True)
    wait(lambda: state(target, spi.STATE_FOCUSED) and not state(trigger, spi.STATE_FOCUSED), "modal focus wrap")
subprocess.run(["xdotool", "key", "space"], check=True)
wait(lambda: state(margins, spi.STATE_CHECKED), "contained action")
subprocess.run(["xdotool", "key", "Escape"], check=True)
wait(lambda: find(window, "Viewer settings") is None and state(trigger, spi.STATE_FOCUSED), "Escape restores trigger")
activate(trigger)
dialog = wait(lambda: find(window, "Viewer settings"), "accessible trigger reopens dialog")
activate(find(dialog, "Done"))
wait(lambda: find(window, "Viewer settings") is None and state(trigger, spi.STATE_FOCUSED), "Done restores trigger")
print("Viewer settings: Enter opens modal dialog; Tab/Shift+Tab wrap both ways; background actions disabled; Escape and Done restore Edit settings focus")

trigger = specimen("Alert dialog", "Clear markers", spi.ROLE_PUSH_BUTTON)
assert trigger.description == "3 timeline markers"
subprocess.run(["xdotool", "key", "Tab", "Return"], check=True)
alert = wait(lambda: find(window, "Clear timeline markers?"), "keyboard opens alert")
assert alert.getRole() == spi.ROLE_ALERT and state(alert, spi.STATE_MODAL)
assert alert.description == "This removes all markers from the timeline."
cancel, confirm = list(alert)
assert [cancel.name, confirm.name] == ["Cancel", "Clear markers"]
wait(lambda: state(cancel, spi.STATE_FOCUSED), "Cancel initially focused")
subprocess.run(["xdotool", "key", "Tab", "Escape"], check=True)
wait(lambda: find(window, "Clear timeline markers?") is None and state(trigger, spi.STATE_FOCUSED), "Escape restores trigger")
assert trigger.description == "3 timeline markers"
activate(trigger)
alert = wait(lambda: find(window, "Clear timeline markers?"), "reopen alert")
activate(find(alert, "Cancel"))
wait(lambda: state(trigger, spi.STATE_FOCUSED) and trigger.description == "3 timeline markers", "Cancel leaves markers intact")
subprocess.run(["xdotool", "key", "Return", "Tab"], check=True)
alert = wait(lambda: find(window, "Clear timeline markers?"), "open for confirmation")
wait(lambda: state(find(alert, "Clear markers"), spi.STATE_FOCUSED), "explicit confirm focused")
subprocess.run(["xdotool", "key", "space"], check=True)
wait(lambda: find(window, "Clear timeline markers?") is None and state(trigger, spi.STATE_FOCUSED) and trigger.description == "0 timeline markers", "explicit confirmation clears markers and restores focus")
print("Clear timeline markers: modal alert, initial Cancel focus; Escape and Cancel preserve 3 markers; explicit confirmation changes 3→0 and restores trigger focus")

trigger = specimen("Sheet", "Open inspector", spi.ROLE_PUSH_BUTTON)
subprocess.run(["xdotool", "key", "Tab", "Return"], check=True)
sheet = wait(lambda: find(window, "Viewer inspector"), "inspector opens at window edge")
assert sheet.getRole() == spi.ROLE_DIALOG and state(sheet, spi.STATE_MODAL)
guides, done = list(sheet)
wait(lambda: state(guides, spi.STATE_FOCUSED), "sheet initial focus")
subprocess.run(["xdotool", "key", "shift+Tab"], check=True)
wait(lambda: state(done, spi.STATE_FOCUSED), "sheet wraps backwards")
subprocess.run(["xdotool", "key", "Escape"], check=True)
wait(lambda: find(window, "Viewer inspector") is None and state(trigger, spi.STATE_FOCUSED), "sheet restores focus")
print("Viewer inspector: modal sheet, initial focus and reverse wrap verified; Escape restores Open inspector focus")

for page, name, role in [
    ("Avatar", "Maya Chen", spi.ROLE_IMAGE),
    ("Kbd", "Control plus K", spi.ROLE_LABEL),
    ("Separator", "Audio track divider", spi.ROLE_SEPARATOR),
    ("Alert", "Clip offline", spi.ROLE_NOTIFICATION),
]:
    item = specimen(page, name, role)
    assert not state(item, spi.STATE_FOCUSABLE)
    if page == "Alert":
        assert item.description == "Locate the source file to resume playback."
    subprocess.run(["xdotool", "key", "Tab"], check=True)
    wait(lambda: any(state(child, spi.STATE_FOCUSED) for child in find(window, "Appearance")), "display item skipped by Tab")
print("Avatar, Kbd, Separator, Alert: accessible names and roles verified, Tab skips all four")

for page, name, role in [
    ("Card", "Interview A", spi.ROLE_GROUPING),
    ("Frame", "Audio preview", spi.ROLE_GROUPING),
    ("Group", "Track types", spi.ROLE_GROUPING),
    ("Empty", "No markers yet", spi.ROLE_GROUPING),
    ("Skeleton", "Loading clip details", spi.ROLE_NOTIFICATION),
    ("Spinner", "Rendering proxy", spi.ROLE_NOTIFICATION),
]:
    item = specimen(page, name, role)
    assert not state(item, spi.STATE_FOCUSABLE)
    if page == "Group":
        assert [child.name for child in item] == ["Video", "Audio", "Captions"]
print("Card, Frame, Group, Empty, Skeleton, Spinner: named groups and loading statuses verified")

bar = specimen("Toolbar", "Marker tools", spi.ROLE_TOOL_BAR)
subprocess.run(["xdotool", "key", "Tab", "Right"], check=True)
wait(lambda: state(find(bar, "Remove"), spi.STATE_FOCUSED), "toolbar roving focus")
activate(find(bar, "Add"))
pages = specimen("Pagination", "Pages", spi.ROLE_GROUPING)
activate(find(pages, "Page 3"))
wait(lambda: state(find(pages, "Page 3"), spi.STATE_CHECKED) and not state(find(pages, "Page 1"), spi.STATE_CHECKED), "current page changes")
trail = specimen("Breadcrumb", "Project path", spi.ROLE_GROUPING)
assert find(trail, "Projects").getRole() == spi.ROLE_LINK
activate(find(trail, "Interview"))
wait(lambda: find(trail, "Sequence") is None and find(trail, "Interview").getRole() == spi.ROLE_LABEL, "ancestor becomes current location")
print("Toolbar arrow focus, pagination selection, and breadcrumb ancestor navigation verified")

field = specimen("OTP field", "OTP field", spi.ROLE_GROUPING)
entry = next(child for child in field if child.getRole() == spi.ROLE_ENTRY)
subprocess.run(["xdotool", "key", "Tab", "type", "12x34567"], check=True)
wait(lambda: entry.queryText().getText(0, -1) == "123456", "OTP ignores letters and excess digits")
subprocess.run(["xdotool", "key", "Left", "BackSpace", "type", "9"], check=True)
wait(lambda: entry.queryText().getText(0, -1) == "123496", "edit middle OTP digit")
trigger = specimen("Drawer", "Track settings", spi.ROLE_PUSH_BUTTON)
activate(trigger)
drawer = wait(lambda: find(window, "Track settings") and next((c for c in window if c.getRole() == spi.ROLE_DIALOG), None), "bottom drawer opens")
assert state(drawer, spi.STATE_MODAL)
subprocess.run(["xdotool", "key", "Escape"], check=True)
wait(lambda: state(trigger, spi.STATE_FOCUSED), "dismiss bottom drawer")
print("OTP accepts six numeric characters with middle edits; Drawer is modal and restores trigger focus")

for page, label, child, role in [
    ("Popover", "Clip details", "Interview A", spi.ROLE_GROUPING),
    ("Tooltip", "Zoom to fit", "Zoom to fit the sequence", spi.ROLE_TOOL_TIP),
    ("Preview card", "Interview A", "Interview A", spi.ROLE_GROUPING),
    ("Toast", "Add marker", "Timeline marker added", spi.ROLE_NOTIFICATION),
]:
    trigger = specimen(page, label, spi.ROLE_PUSH_BUTTON)
    subprocess.run(["xdotool", "key", "Tab"], check=True)
    if page in ("Popover", "Toast"):
        subprocess.run(["xdotool", "key", "Return"], check=True)
    content = wait(lambda: find(trigger, child), page + " appears")
    assert content.getRole() == role and state(trigger, spi.STATE_FOCUSED)
    if page != "Toast":
        subprocess.run(["xdotool", "key", "Escape"], check=True)
    wait(lambda: find(trigger, child) is None, page + " dismisses")
print("Popover, Tooltip, Preview card and Toast expose their content without stealing focus; Toast expires automatically")

grid = specimen("Calendar", "Review calendar", spi.ROLE_GROUPING)
subprocess.run(["xdotool", "key", "Tab", "Down", "Return"], check=True)
wait(lambda: state(find(grid, "2026-12-03"), spi.STATE_CHECKED), "advance a week across month boundary")
trigger = specimen("Date picker", "Choose date", spi.ROLE_PUSH_BUTTON)
activate(trigger)
subprocess.run(["xdotool", "key", "Right", "Return"], check=True)
wait(lambda: trigger.description == "2026-11-27" and state(trigger, spi.STATE_FOCUSED), "commit date and restore focus")
activate(trigger)
subprocess.run(["xdotool", "key", "Next", "Escape"], check=True)
wait(lambda: trigger.childCount == 0 and trigger.description == "2026-11-27", "Escape retains committed date")
print("Calendar crosses November into December; Date picker commits, restores focus, and cancels without changing the date")

for page, label, opener in [("Menu", "Actions", "Return"), ("Context menu", "Timeline clip", "shift+F10")]:
    trigger = specimen(page, label, spi.ROLE_PUSH_BUTTON)
    subprocess.run(["xdotool", "key", "Tab", opener], check=True)
    menu = wait(lambda: find(trigger, "Marker actions"), "open actions menu")
    assert menu.getRole() == spi.ROLE_MENU
    snap = find(menu, "Snap to markers")
    assert snap.getRole() == spi.ROLE_CHECK_MENU_ITEM and state(snap, spi.STATE_CHECKED) == (page == "Menu")
    subprocess.run(["xdotool", "key", "Down", "Return"], check=True)
    wait(lambda: trigger.description == "Remove marker" and state(trigger, spi.STATE_FOCUSED), "execute focused action")
    # The on/off item turns off and on.
    subprocess.run(["xdotool", "key", opener, "Up", "Return"], check=True)
    wait(lambda: trigger.description == "Snap to markers", "toggle the on/off item")
    if page == "Context menu":
        subprocess.run(["xdotool", "mousemove", "--window", wid, "750", "224", "click", "3"], check=True)
        wait(lambda: find(trigger, "Marker actions"), "right click opens context menu")
        subprocess.run(["xdotool", "key", "Escape", "mousedown", "1"], check=True)
        try:
            wait(lambda: find(trigger, "Marker actions"), "long press opens context menu")
        finally:
            subprocess.run(["xdotool", "mouseup", "1"], check=True)
        subprocess.run(["xdotool", "key", "Escape"], check=True)

tracks = specimen("Sidebar", "Track navigation", spi.ROLE_GROUPING)
activate(find(tracks, "Music"))
wait(lambda: state(find(tracks, "Music"), spi.STATE_CHECKED), "navigate sidebar")
activate(find(tracks, "Hide tracks"))
wait(lambda: tracks.childCount == 1 and find(tracks, "Show tracks"), "collapse sidebar")
table = specimen("Table", "Clip inventory", spi.ROLE_TABLE)
assert [c.name for c in table[0]] == ["Clip", "Track", "Duration"]
assert table[1][2].getRole() == spi.ROLE_TABLE_CELL and table[1][2].name == "04:32"
assert table.queryTable().nRows == 3 and table.queryTable().nColumns == 3
assert table.queryTable().getAccessibleAt(0, 2).name == "04:32"
scroll = specimen("Scroll area", "Scenes", spi.ROLE_SCROLL_PANE)
subprocess.run(["xdotool", "key", "Tab", "End"], check=True)
wait(lambda: find(scroll, "Scene 08") and not find(scroll, "Scene 01"), "scroll to last scene")
subprocess.run(["xdotool", "mousemove", "--window", wid, "490", "294", "mousedown", "1",
                "mousemove", "--window", wid, "490", "205", "mouseup", "1"], check=True)
wait(lambda: find(scroll, "Scene 01"), "drag scrollbar back to first scene")
trigger = specimen("Command", "Find command", spi.ROLE_PUSH_BUTTON)
activate(trigger)
palette = wait(lambda: find(window, "Command palette"), "command palette opens")
subprocess.run(["xdotool", "type", "clear"], check=True)
wait(lambda: find(palette, "Clear markers") and not find(palette, "Add marker"), "filter commands")
subprocess.run(["xdotool", "key", "Return"], check=True)
wait(lambda: not find(window, "Command palette") and state(trigger, spi.STATE_FOCUSED), "execute command and restore focus")
print("Menu and Context menu execute the focused action; Sidebar collapses; Table exposes data cells; Scroll area reaches the last row; Command filters, executes and restores focus")


def selection(text):
    return tuple(text.getSelection(0)) if text.getNSelections() else None


def keys(*names):
    subprocess.run(["xdotool", "key", "--delay", "40", *names], check=True)


field = specimen("Input", "Input", spi.ROLE_GROUPING)
entry = list(field)[1]
text = entry.queryText()
subprocess.run(["xdotool", "mousemove", "--window", wid, "700", "254", "click", "1"], check=True)
wait(lambda: state(entry, spi.STATE_FOCUSED), "click focuses entry")
keys("ctrl+a")
subprocess.run(["xdotool", "type", "Rough cut one"], check=True)
wait(lambda: text.getText(0, -1) == "Rough cut one" and selection(text) is None, "typing replaces the selection")
keys("ctrl+a")
wait(lambda: selection(text) == (0, 13), "Ctrl+A selects all")
keys("End", "shift+Left", "shift+Left")
wait(lambda: selection(text) == (11, 13), "Shift+Left extends by character")
keys("ctrl+shift+Left", "ctrl+shift+Left")
wait(lambda: selection(text) == (6, 13), "Ctrl+Shift+Left extends by word")
subprocess.run(["xdotool", "type", "take"], check=True)
wait(lambda: text.getText(0, -1) == "Rough take", "typing replaces the word selection")
keys("ctrl+BackSpace")
wait(lambda: text.getText(0, -1) == "Rough ", "Ctrl+Backspace erases a word")
keys("ctrl+a", "ctrl+x")
wait(lambda: text.getText(0, -1) == "", "Ctrl+X cuts")
keys("ctrl+v", "ctrl+v")
wait(lambda: text.getText(0, -1) == "Rough Rough ", "Ctrl+V pastes")
keys("ctrl+a")
subprocess.run(["xdotool", "type", "Rough cut one"], check=True)
subprocess.run(["xdotool", "mousemove", "--window", wid, "286", "254", "click", "--repeat", "2", "--delay", "80", "1"], check=True)
wait(lambda: selection(text) == (0, 5), "double-click selects a word")
subprocess.run(["xdotool", "click", "--repeat", "3", "--delay", "80", "1"], check=True)
wait(lambda: selection(text) == (0, 13), "triple-click selects the line")
subprocess.run(["xdotool", "sleep", "0.6", "mousemove", "--window", wid, "262", "254", "mousedown", "1",
                "mousemove", "--window", wid, "280", "254", "mousemove", "--window", wid, "300", "254", "mouseup", "1"], check=True)
wait(lambda: selection(text) and selection(text)[0] == 0 and 0 < selection(text)[1] < 6, "dragging selects")
dragged = selection(text)
subprocess.run(["xdotool", "mousemove", "--window", wid, "500", "254", "sleep", "0.3", "mousemove", "--window", wid, "800", "254", "sleep", "0.3"], check=True)
wait(lambda: True, "flush pointer motion")
assert selection(text) == dragged, f"motion after release changed the selection: {selection(text)} != {dragged}"
subprocess.run(["xdotool", "keydown", "shift", "mousemove", "--window", wid, "800", "254", "click", "1", "keyup", "shift"], check=True)
wait(lambda: selection(text) == (0, 13), "Shift+click extends the selection")
keys("Left")
wait(lambda: selection(text) is None and text.caretOffset == 0, "Left collapses to the selection start")

notes = specimen("Textarea", "Textarea", spi.ROLE_GROUPING)
entry = list(notes)[1]
text = entry.queryText()
first = text.getText(0, -1).split("\n")[0]
subprocess.run(["xdotool", "sleep", "0.6", "mousemove", "--window", wid, "300", "250", "click", "--repeat", "3", "--delay", "80", "1"], check=True)
wait(lambda: selection(text) == (0, len(first)), "triple-click selects one line")
keys("Home", "shift+Down")
wait(lambda: selection(text) and selection(text)[0] == 0 and selection(text)[1] > len(first), "Shift+Down extends across lines")
keys("ctrl+a")
wait(lambda: selection(text) == (0, text.characterCount), "Ctrl+A selects all text")
print("Text selection: Ctrl+A, Shift and Ctrl+Shift arrows, typing over selections, Ctrl+Backspace, cut and paste; double, triple and drag selection, Shift+click; textarea lines and Shift+Down")

# Popup rows sit below the 42 px trigger at (600, 203): 6 px gap, 4 px inset, 36 px rows.
for page, name, popup_name, query, hovered in [
    ("Combobox", "Source clip", "Matching clips", "INTER", "Interview B"),
    ("Autocomplete", "Marker label", "Suggested labels", "SCENE", "Scene end"),
]:
    box = specimen(page, name, spi.ROLE_COMBO_BOX)
    subprocess.run(["xdotool", "mousemove", "--window", wid, "40", "600", "key", "Tab", "ctrl+a", "type", query], check=True)
    popup = wait(lambda: find(box, popup_name) if find(box, popup_name) and find(find(box, popup_name), hovered) else None, page + " suggestions")
    if page == "Autocomplete":
        assert not any(state(option, spi.STATE_FOCUSED) for option in popup), "no highlight before hover or arrows"
    subprocess.run(["xdotool", "mousemove", "--window", wid, "700", "305", "mousemove", "--window", wid, "700", "309"], check=True)
    wait(lambda: state(find(find(box, popup_name), hovered), spi.STATE_FOCUSED), page + " hover highlights")
    subprocess.run(["xdotool", "key", "Return"], check=True)
    wait(lambda: box.queryText().getText(0, -1) == hovered and box.childCount == 0, page + " Enter accepts the hovered option")
print("Combobox and Autocomplete: pointer hover highlights the option under it and Enter accepts it; Autocomplete shows no highlight before browsing")

# The 440 × 210 palette is centered in the 960 × 640 window; search text starts at x 280, centered on y 239.
trigger = specimen("Command", "Find command", spi.ROLE_PUSH_BUTTON)
activate(trigger)
palette = wait(lambda: find(window, "Command palette"), "palette opens")
search = find(palette, "Search commands")
text = search.queryText()
subprocess.run(["xdotool", "type", "clear markers"], check=True)
wait(lambda: text.getText(0, -1) == "clear markers", "type a query")
subprocess.run(["xdotool", "mousemove", "--window", wid, "295", "239", "click", "--repeat", "2", "--delay", "80", "1"], check=True)
wait(lambda: selection(text) == (0, 5), "double-click selects a word in the palette")
subprocess.run(["xdotool", "sleep", "0.6", "mousemove", "--window", wid, "281", "239", "mousedown", "1",
                "mousemove", "--window", wid, "300", "239", "mousemove", "--window", wid, "340", "239", "mouseup", "1"], check=True)
wait(lambda: selection(text) and selection(text)[0] == 0 and selection(text)[1] > 5, "drag selects in the palette")
dragged = selection(text)
subprocess.run(["xdotool", "mousemove", "--window", wid, "600", "239", "sleep", "0.3"], check=True)
wait(lambda: True, "flush pointer motion")
assert selection(text) == dragged and find(window, "Command palette"), "release ends the drag and keeps the palette open"
subprocess.run(["xdotool", "key", "Escape"], check=True)
wait(lambda: not find(window, "Command palette"), "Escape closes the palette")
print("Command palette: double-click and drag select in the search field; release ends the drag")

def focused_day(grid):
    return next((day.name for day in grid if state(day, spi.STATE_FOCUSED)), None)


# The grid's top-left corner is (260, 204); day rows start 76 px down, in 36 px cells.
grid = specimen("Calendar", "Review calendar", spi.ROLE_GROUPING)
keys("Tab")
start = wait(lambda: focused_day(grid), "a day takes focus")
keys("Home")
wait(lambda: focused_day(grid) == "2026-11-29", "Home moves to the start of the week, across months")
keys("End")
wait(lambda: focused_day(grid) == "2026-12-05", "End moves to the end of the week")
keys("shift+Next")
wait(lambda: focused_day(grid) == "2027-12-05", "Shift+Page Down moves a year")
subprocess.run(["xdotool", "mousemove", "--window", wid, "278", "298", "click", "1"], check=True)
wait(lambda: find(grid, "2027-11-28") and state(find(grid, "2027-11-28"), spi.STATE_CHECKED), "clicking a day from the previous month selects it and shows that month")
print(f"Calendar: focus starts on {start}; Home and End reach week edges, Shift+Page Down moves a year; clicking an outside day selects it and changes month")

field = specimen("Input", "Input", spi.ROLE_GROUPING)
entry = list(field)[1]
text = entry.queryText()
subprocess.run(["xdotool", "mousemove", "--window", wid, "700", "254", "click", "1"], check=True)
wait(lambda: state(entry, spi.STATE_FOCUSED), "focus entry for undo")
original = text.getText(0, -1)
keys("End")
subprocess.run(["xdotool", "type", " final cut"], check=True)
wait(lambda: text.getText(0, -1) == original + " final cut", "type two words")
keys("ctrl+z")
wait(lambda: text.getText(0, -1) == original + " final", "Ctrl+Z undoes the last word")
keys("ctrl+z")
wait(lambda: text.getText(0, -1) == original, "Ctrl+Z undoes the previous word")
keys("ctrl+shift+z")
wait(lambda: text.getText(0, -1) == original + " final", "Ctrl+Shift+Z redoes")
keys("ctrl+y")
wait(lambda: text.getText(0, -1) == original + " final cut", "Ctrl+Y redoes")
keys("ctrl+a", "Delete")
wait(lambda: text.getText(0, -1) == "", "delete everything")
keys("ctrl+z")
wait(lambda: text.getText(0, -1) == original + " final cut" and selection(text) == (0, len(original) + 10), "undo restores deleted text and its selection")

notes = specimen("Textarea", "Textarea", spi.ROLE_GROUPING)
entry = list(notes)[1]
text = entry.queryText()
before = text.getText(0, -1)
keys("Tab", "ctrl+End", "Return")
subprocess.run(["xdotool", "type", "Mix"], check=True)
wait(lambda: text.getText(0, -1) == before + "\nMix", "type a new line")
keys("ctrl+z")
wait(lambda: text.getText(0, -1) == before + "\n", "undo typing")
keys("ctrl+z")
wait(lambda: text.getText(0, -1) == before, "undo the line break")
print("Undo: Ctrl+Z undoes word by word; Ctrl+Shift+Z and Ctrl+Y redo; deleting a selection restores it; textarea undoes typing and line breaks")


def drag(start, end):
    subprocess.run(["xdotool", "mousemove", "--window", wid, *map(str, start), "mousedown", "1",
                    "mousemove", "--window", wid, str((start[0] + end[0]) // 2), str((start[1] + end[1]) // 2),
                    "mousemove", "--window", wid, *map(str, end), "mouseup", "1", "sleep", "0.3"], check=True)
    wait(lambda: True, "flush pointer events")


# Specimens are right-aligned at x 824 and centered on y 224 in the 960 × 640 window.
outside = (500, 450)
checks = []
for page, name, role, center, value in [
    ("Switch", "Show guides", spi.ROLE_TOGGLE_BUTTON, (801, 224), lambda n: state(n, spi.STATE_CHECKED)),
    ("Checkbox", "Snap to grid", spi.ROLE_TOGGLE_BUTTON, (812, 224), lambda n: state(n, spi.STATE_CHECKED)),
    ("Toggle", "Bold", spi.ROLE_TOGGLE_BUTTON, (765, 224), lambda n: state(n, spi.STATE_CHECKED)),
]:
    node = specimen(page, name, role)
    before = value(node)
    drag(outside, center)
    assert value(node) == before, f"{page}: releasing over it after pressing elsewhere toggled it"
    drag(center, outside)
    assert value(node) == before, f"{page}: pressing it and releasing elsewhere toggled it"
    subprocess.run(["xdotool", "mousemove", "--window", wid, *map(str, center), "click", "1"], check=True)
    wait(lambda: value(node) != before, f"{page}: a click still toggles it")
    checks.append(page)

button = specimen("Button", "Add marker", spi.ROLE_PUSH_BUTTON)
before = button.description
drag(outside, (765, 224))
drag((765, 224), outside)
assert button.description == before, f"Button activated by a press that ended elsewhere: {before} → {button.description}"
subprocess.run(["xdotool", "mousemove", "--window", wid, "765", "224", "click", "1"], check=True)
wait(lambda: button.description != before, "a click still activates the button")
checks.append("Button")

view = specimen("Segmented control", "View", spi.ROLE_GROUPING)
segment = lambda name: find(view, name)
assert [c.getRole() for c in view] == [spi.ROLE_RADIO_BUTTON] * 3 and state(segment("Board"), spi.STATE_CHECKED)
drag(outside, (784, 224))
drag((624, 224), (784, 224))
assert state(segment("Board"), spi.STATE_CHECKED), "segment changed by a press that ended on another segment"
subprocess.run(["xdotool", "mousemove", "--window", wid, "784", "224", "click", "1"], check=True)
wait(lambda: state(segment("Timeline"), spi.STATE_CHECKED) and not state(segment("Board"), spi.STATE_CHECKED), "clicking a segment selects it")
activate(segment("List"))
wait(lambda: state(segment("List"), spi.STATE_CHECKED), "AT-SPI selects a segment")
checks.append("Segmented control")
print(f"Press and release: {', '.join(checks)} activate only when pressed and released on the same target; segmented control exposes three radio buttons")

# The list box sits at (256, 200) with 52 px rows; the default window is 960 × 640.
clips = specimen("List box", "Clips", spi.ROLE_LIST_BOX)
names = [c.name for c in clips]
assert names[:3] == ["Interview A", "Interview B", "Wide shot"] and len(names) == 8
assert state(clips[0], spi.STATE_SELECTED)
keys("Tab", "Down")
wait(lambda: state(clips[1], spi.STATE_SELECTED) and state(clips[1], spi.STATE_FOCUSED), "Down selects the next clip")
keys("End")
wait(lambda: state(clips[7], spi.STATE_SELECTED), "End selects the last clip")
keys("Home")
wait(lambda: state(clips[0], spi.STATE_SELECTED), "Home selects the first clip")
subprocess.run(["xdotool", "mousemove", "--window", wid, "400", "335", "click", "1"], check=True)
wait(lambda: state(clips[2], spi.STATE_SELECTED), "clicking a row selects it")
action = clips[5].queryAction()
assert action.getName(0) == "activate" and action.doAction(0)
wait(lambda: state(clips[5], spi.STATE_SELECTED) and not state(clips[2], spi.STATE_SELECTED), "AT-SPI selects a clip")

props = specimen("Property list", "Clip properties", spi.ROLE_GROUPING)
assert [c.name for c in props][:2] == ["Duration: 00:04:32:00", "Resolution: 3840 × 2160"]
assert not state(props, spi.STATE_FOCUSABLE)
print("List box: arrows, Home and End move a single selection; clicks and AT-SPI select clips. Property list: label and value announced together")
