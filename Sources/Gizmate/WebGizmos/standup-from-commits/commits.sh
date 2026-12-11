#!/bin/zsh
# Reads, never writes: the person's own commits between two times, from every git repo under their home folder.
# usage: commits.sh <since ISO> <until ISO>
since="$1"; until="$2"
emails=("${(@f)$(git config --global --get-all user.email 2>/dev/null)}")
name="$(git config --global user.name 2>/dev/null)"
find "$HOME" -maxdepth 5 \
  \( -name '.*' ! -name .git -o -name Library -o -name node_modules -o -name Pictures -o -name Movies -o -name Music \
     -o -name Applications -o -name vendor -o -name build -o -name dist -o -name Pods \) -prune \
  -o -type d -name .git -print 2>/dev/null |
while read -r gitdir; do
  repo="${gitdir:h}"
  authors=()
  for e in $emails; do [[ -n "$e" ]] && authors+=(--author="$e"); done
  [[ -n "$name" ]] && authors+=(--author="$name")
  [[ -z "$authors" ]] && continue
  out=$(git -C "$repo" log --all --no-merges --since="$since" --until="$until" "${authors[@]}" \
        --date=format:%H:%M --pretty=format:'%ad%x09%s%x09%D' --shortstat 2>/dev/null)
  [[ -z "$out" ]] && continue
  branch=$(git -C "$repo" rev-parse --abbrev-ref HEAD 2>/dev/null)
  print -r -- "## ${repo:t} (${repo/#$HOME/~}, on $branch)"
  print -r -- "$out" | grep -v '^$'
  print
done
