#!/bin/zsh
# clean.sh shots          old screenshots, one path a line (reads only): files macOS marked as screen captures,
#                         over 30 days old, lying loose on the Desktop or in the screenshot folder, never in subfolders
# clean.sh clear <folder> empties Caches, Logs or Xcode's DerivedData, keeping the folder; what macOS protects is skipped
emulate -L zsh
case "$1" in
  shots)
    loc=$(defaults read com.apple.screencapture location 2>/dev/null)
    loc=${loc/#\~/$HOME}; loc=${loc%/}
    dirs=("$HOME/Desktop")
    [[ -d "$loc" && "$loc" != "$HOME/Desktop" ]] && dirs+=("$loc")
    for d in $dirs; do
      mdfind -onlyin "$d" 'kMDItemIsScreenCapture == 1 && kMDItemFSCreationDate < $time.today(-30)' 2>/dev/null |
        awk -v d="$d/" 'index($0, d) == 1 && index(substr($0, length(d) + 1), "/") == 0'
    done ;;
  clear)
    case "$2" in
      "$HOME/Library/Caches"|"$HOME/Library/Logs"|"$HOME/Library/Developer/Xcode/DerivedData") ;;
      *) print -u2 "clean.sh clears only Caches, Logs and DerivedData"; exit 2 ;;
    esac
    for item in "$2"/*(DN); do rm -rf -- "$item" 2>/dev/null; done
    exit 0 ;;
  *) print -u2 "usage: clean.sh shots | clear <folder>"; exit 2 ;;
esac
