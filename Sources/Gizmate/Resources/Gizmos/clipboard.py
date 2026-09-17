# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Clipboard history resident: every copy, text, picture or file, lands at the top."""
import hashlib
import json
import os
import shutil
import time
import uuid

MAX_ITEMS = 200


def digest(text=None, path=None):
    if path:
        with open(path, "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()
    return hashlib.sha256(text.encode()).hexdigest()


def record(items, inputs):
    text = inputs.get("text")
    image = inputs.get("image")
    file = inputs.get("file")
    if isinstance(image, dict) and image.get("path"):
        # The retained artifact's path: it lasts, the Inputs copy does not.
        key = digest(path=image["path"])
        item = {"content": image, "picture": image, "chars": int(image.get("byteCount") or 0)}
    elif isinstance(file, dict) and file.get("path"):
        # A file is kept where the person keeps it, never copied: the row
        # drags out their own file. Finder copies the name as text beside
        # it, so the file wins over that text. Two copies of one path are
        # one row, by the path rather than the bytes: hashing a 3 GB video
        # on every copy is a second of the clipboard's time.
        key = digest(text=file["path"])
        name = file.get("name") or file["path"].rsplit("/", 1)[-1]
        item = {"content": file, "file": file, "text": name, "chars": int(file.get("byteCount") or 0)}
    elif isinstance(text, str) and text.strip():
        key = digest(text=text)
        body = text.strip()
        # The card shows the start of a long copy; Copy puts the whole of it back.
        item = {"content": text, "text": body if len(body) <= 400 else body[:400] + "…", "chars": len(text)}
    else:
        return items
    # A copy seen before (Copy again is one) moves to the top rather than
    # repeating, and keeps its pin.
    seen = next((i for i in items if i.get("hash") == key), None)
    items = [i for i in items if i.get("hash") != key]
    item.update({"id": uuid.uuid4().hex, "hash": key, "time": time.strftime("%H:%M"),
                 "pinned": bool(seen and seen.get("pinned"))})
    items.insert(0, item)
    rest = [i for i in items if not i.get("pinned")]
    del rest[MAX_ITEMS:]
    return [i for i in items if i.get("pinned")] + rest


def pin(items, inputs):
    """Pinned rows stay at the top, newest pinned first; a second press unpins."""
    wanted = inputs.get("id")
    for item in items:
        if item.get("id") == wanted:
            item["pinned"] = not item.get("pinned")
            break
    else:
        raise SystemExit("That row is no longer in the history.")
    return [i for i in items if i.get("pinned")] + [i for i in items if not i.get("pinned")]


def copy(items, inputs):
    """One row back on the clipboard: its text, or its picture copied into the
    workspace, since a file output must be under GIZMO_WORKSPACE.

    A file row gives its path as text. The clipboard takes text and pictures,
    and a file output would have to be copied under GIZMO_WORKSPACE first,
    which for a video is the file again on every press. Dragging the row out
    is how the file itself moves.
    """
    wanted = inputs.get("id")
    for item in items:
        if item.get("id") != wanted:
            continue
        content = item.get("content")
        if isinstance(content, dict) and "picture" in item:
            target = os.path.join(os.environ["GIZMO_WORKSPACE"], "picture.png")
            shutil.copyfile(content["path"], target)
            return {"picture": {"path": target, "mediaType": "image/png", "name": "picture.png"}}
        if isinstance(content, dict):
            return {"text": content["path"]}
        return {"text": content}
    raise SystemExit("That row is no longer in the history.")


def main():
    with open(os.environ["GIZMO_INPUT_FILE"]) as f:
        run = json.load(f)
    state = run.get("state") or {}
    items = [i for i in (state.get("items") or []) if isinstance(i, dict)]
    # Rows revision 2 recorded held their text under "text" and no hash.
    for item in items:
        if "content" not in item and isinstance(item.get("text"), str):
            item["content"] = item["text"]
            item.setdefault("hash", digest(text=item["content"]))
        if "text" not in item and "picture" not in item and "file" not in item:
            content = item.get("content")
            if isinstance(content, dict) and str(content.get("mediaType", "")).startswith("image/"):
                item["picture"] = content
            elif isinstance(content, dict): item["file"] = content
            elif isinstance(content, str): item["text"] = content.strip()[:400]
        item.pop("preview", None)
    inputs = run.get("inputs") or {}
    outputs = {}
    op = run.get("operationID")
    if op == "clear":
        items = []
    elif op in ("copy", "paste"):
        # The same row, two ways out: copy puts it on the clipboard, paste
        # (a press on the card) types it into the application in front.
        outputs = copy(items, inputs)
    elif op == "pin":
        items = pin(items, inputs)
    else:
        items = record(items, inputs)
    for item in items:
        item["label"] = ("Pinned · " if item.get("pinned") else "") + item.get("time", "")
    with open(os.environ["GIZMO_RESULT_FILE"], "w") as f:
        json.dump({"outputs": outputs, "state": {"items": items, "count": len(items)}}, f)


main()
