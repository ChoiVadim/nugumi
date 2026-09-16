# Codex-like Home chat implementation plan

## Goal

Make the Home agent session survive section changes, present a quiet Codex-like transcript, and constrain every agent clarification to clickable choices.

## Global constraints

- Keep the conversation and sidecar lifecycle owned by `AgentCoreConversation` / app services, never a transient SwiftUI view.
- Hide reasoning, routine tool events, fake thinking labels, and pre-tool assistant narration from the visible transcript.
- Keep final assistant responses, drafts/results, reusable artifacts, and actionable errors visible.
- `ask_user` questions must contain 2–4 non-empty choices. The UI has no free-form answer field or Continue button and always offers `Let Gizmate decide`.
- Use one option-only question component for current AgentCore and legacy builder flows.
- Preserve the normal chat composer for user-authored prompts and steering.
- Capture sidecar stderr and exit status without exposing credentials.
- Do not touch unrelated Notes work already present in the worktree.

## Task 1: Agent protocol and clean transcript

1. Add failing TypeScript tests for structured questions and suppression of assistant text from tool-use messages.
2. Change `ask_user` schema to structured question items with 2–4 choices.
3. Buffer/publish only final assistant text while retaining internal reasoning and tool execution.
4. Simplify the core system prompt around direct action, quiet tools, bounded choices, and typed results.

## Task 2: Swift lifecycle, diagnostics, and question model

1. Add failing Swift tests for structured question parsing, process exit diagnostics, and view-independent conversation continuity.
2. Remove view-owned `resume()` startup and keep session execution owned by the conversation/service.
3. Parse structured questions and preserve option selections through `ask_user` responses.
4. Capture sanitized sidecar stderr and termination status.

## Task 3: Chat presentation and legacy convergence

1. Add failing tests for visible timeline projection and option-only question behavior.
2. Remove `Working` and routine tool event rows from Home.
3. Replace free-form clarification controls with clickable options and `Let Gizmate decide`.
4. Apply the same option-only behavior to the legacy builder question surface.
5. Run focused tests, full Swift/TypeScript tests, package the app, and verify Home → Ring → Home during an active turn.

## Task 4: Final integration gaps

1. Redact credential-shaped values from both assignment text and serialized JSON stderr before displaying diagnostics.
2. Preserve useful assistant text when the model stops at its output limit and expose an actionable truncation error.
3. Replace the saved custom-agent free-text `NSAlert` clarification with the same option-only choice experience.
4. Store partial multi-question answers with the conversation so section changes preserve progress.
