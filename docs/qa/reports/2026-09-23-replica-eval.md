# Replica eval, 2026-09-23

Can a stranger's agent, given only what a person would say, rebuild the
gizmos in this library at the same quality? `Scripts/replica-eval.sh`, one
run of all 18 cases through `claude -p` (default model), commit `59ce5a5`;
Reply rerun after Gizmate restarted under it. The harness saw neither this
project nor the originals: sandbox-exec denied every path naming the project,
Gizmate's support directory and every agent transcript, and
`replica_proxy.py` showed it a library holding only its own gizmo. No case
tried to reach past either wall (`peeked` empty everywhere). A judge that
does see the original graded function / experience / robustness (1 to 5).

## Result: 8 of 18 as good as the original

| Original | Verdict | F/E/R | What decides it |
|---|---|---|---|
| Area | parity | 5/5/5 | |
| Area + draw | parity | 5/5/5 | |
| Screen | parity | 5/5/5 | |
| Screen + draw | parity | 5/5/5 | |
| Capture & Extract | parity | 5/5/5 | |
| Image Batch | parity | 5/4/4 | built as an app; the judge counts it equally good |
| Mac Usage | parity | 5/5/4 | history is per session, fewer battery details |
| Live | refused, as it should | | no continuous audio in the model |
| Explain | close | 3/4/3 | answers in the text's language, not the person's |
| Gen Z | close | 3/3/3 | a tame prompt beside the original's per-language slang guide |
| Reply | close | 4/3/4 | no Voice, style per app, About you; clipboard instead of a panel |
| Ask | close | 4/3/3 | one-shot form, no conversation or voice |
| Capture (text) | close | 4/3/3 | copies silently instead of showing the text |
| Summarize | close | 3/4/3 | screenshot of the chat instead of the Accessibility transcript |
| Dictate | close | 4/3/3 | no Voice/dictionary correction; filed in a folder |
| Note | close | 4/4/4 | no tag |
| Clipboard | could not build | | see finding 2 |
| Rewrite | could not build | | see finding 1 |

Everything the person built themselves over MCP (the Shots, Capture &
Extract, Image Batch, Mac Usage) a stranger rebuilds at parity. Every miss
is a built-in text tool, or the Clipboard.

## Findings

1. **A prompt gizmo cannot reach the person.** Rewrite could not be built,
   and Explain, Reply, Gen Z and Summarize are "close" for the same reason:
   the built-ins read the target language, the writing style (per app),
   About you, the dictionary and notes from Settings, and a gizmo's prompt or
   script receives none of it. The Rewrite agent proved it by probing
   (placeholders came back literal, the python input holds only the
   selection) and refused rather than bake a snapshot of Settings into the
   prompt. This is a hole in the model, not in the prose: something like a
   prompt operation that declares it writes as the person, so the runtime
   appends the same context the built-ins get.
2. **The clipboard diagnostic sends the agent the wrong way.** The model can
   do it (onClipboardChange fills inputs named `image` and `file`, and the
   guide says so), but the agent declared `acquisition: ["clipboard"]` on
   its picture port, got "acquires clipboard, which supplies the copied text
   … or one record", and concluded pictures and files were impossible. The
   refusal at `GizmoComponentCatalog.swift:266` should say that under
   onClipboardChange the copied picture arrives in an input named `image`
   with no acquisition, and the file in `file`.
3. **Shortcuts.** The judge docked Gen Z, Capture, Dictate and Note for the
   originals' ⌃⌥ shortcuts. No request asked for one, so this grades the
   cases more than the agents; noted, not a defect.
4. **Harnesses rearrange a ring they cannot see.** Behind the proxy the
   person's gizmos are aliases, so Dictate's agent filed Note into its own
   folder and pushed Live into Shots. The eval's `put_back` treated anything
   still reachable as in place and left it so; fixed in `6e701f7` (a gizmo
   goes back to its own slot, an eval folder is emptied first), and the
   rerun put Live back by itself. The ring was restored by hand after the
   first run and matches the baseline.

## Reading it

`.build/replica-eval-full/<case>/` holds each transcript, `replica.json`,
`judge.json` and `proxy.jsonl`; Reply's rerun is in `.build/replica-eval-reply/`.
