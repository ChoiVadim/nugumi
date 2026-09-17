# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""One screenshot: named by the moment, kept in ~/Desktop/Screenshots, and
returned so the clipboard delivery copies it."""
import json
import os
import shutil
import time

FOLDER = os.path.expanduser("~/Desktop/Screenshots")


def main():
    with open(os.environ["GIZMO_INPUT_FILE"]) as f:
        run = json.load(f)
    image = (run.get("inputs") or {}).get("image")
    if not isinstance(image, dict) or not image.get("path"):
        raise SystemExit("No screenshot was taken.")
    name = time.strftime("Screenshot %Y-%m-%d at %H.%M.%S") + ".png"
    kept = os.path.join(os.environ["GIZMO_WORKSPACE"], name)
    shutil.copyfile(image["path"], kept)
    os.makedirs(FOLDER, exist_ok=True)
    saved = os.path.join(FOLDER, name)
    shutil.copyfile(image["path"], saved)
    print(f"Saved {saved}")
    with open(os.environ["GIZMO_RESULT_FILE"], "w") as f:
        json.dump({"outputs": {"picture": {"path": kept, "mediaType": "image/png", "name": name}}}, f)


main()
