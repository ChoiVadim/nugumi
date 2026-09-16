# Final integration fix report

## Scope and decisions

Implemented the four final-review findings only:

1. Sidecar diagnostic redaction now accepts quoted credential keys and escaped quote characters inside values. Sanitization still occurs before the 4,096-byte display cap; the live stderr capture still omits raw lines over its 4,096-byte bound.
2. Pi `stopReason: length` publishes and restores useful partial assistant text. The turn rejects with an output-limit error that tells the user to continue or request a shorter response. Ordinary tool-use narration remains hidden.
3. Saved-agent questions use `ChatChoiceCard` inside the existing owner-bound sheet. Every offered option and `Let Gizmate decide` completes the sheet immediately. The only separate alert button is Cancel. The existing permission-owner lookup, missing-owner cancellation, pending-question dismissal, and execution cleanup remain in place.
4. The pending `AgentCoreQuestion` owned by `AgentCoreConversation` now carries partial answers and the next unanswered item. Home has no question-answer `@State`. Only a complete answer set resumes the host request or appends the user transcript entry. Choice callbacks include the question ID and item index to reject stale/double selections. Cancel and replacement questions discard pending progress.

Progress is retained for the lifetime of the active service conversation, including Home → Ring → Home. A process/app restart does not restore a pending host continuation; this change does not claim restart continuation support.

## Observed RED

- `AgentCoreConversationTests.testSidecarDiagnosticRedactsQuotedJSONCredentialValuesBeforeBounding`: the original sanitizer exposed the synthetic JSON credentials (including an escaped-quote suffix and the tail of an 8 KiB value). The paired red run executed two tests with nine assertion failures. Log: `/tmp/gizmate-final-fix-swift-red.log`.
- `AgentCoreConversationTests.testPartialQuestionAnswersSurviveReacquiringConversationAndSubmitOnlyWhenComplete`: after two separate choices and reacquiring Home from the service, the question remained pending and no completed answer existed. Same RED log.
- `output limit preserves partial text in events and resumed transcript and rejects with recovery guidance`: the controlled native Pi provider returned `length`; the original code failed with `Missing expected rejection`.
- `AgentCoreQuestionSheetTests`: first extracted the existing alert construction unchanged into a small presenter to exercise the actual sheet. The option-only expectations then failed because the alert still contained Continue/Cancel and its accessory was an `NSTextField`, not `NSHostingView<ChatChoiceCard>`. Two tests failed; existing cancellation passed. Log: `/tmp/gizmate-final-fix-sheet-red.log`.

## GREEN and verification

- Focused Swift: `swift test --filter 'AgentCoreConversationTests|AgentCoreTransportTests|AgentCoreQuestionSheetTests|HomeChatPaneTests'` — 19 tests, 0 failures. Includes real sheet attachment, selected choice, decision delegation, programmatic dismissal, stale selection rejection, and deferred host submission. Log: `/tmp/gizmate-final-fix-focused-green.log`.
- Focused native Pi output-limit regression — passed, including reopening the durable session and continuing successfully.
- Full Swift: `swift test` — 1,019 executed, 1 skipped, 0 failures. Existing opt-in Kakao database test skipped. Log: `/tmp/gizmate-final-fix-swift-full.log`.
- Full ToolAgent: `pnpm test` — 55 passed; build passed.
- TypeScript: `pnpm typecheck` — source and test typechecks passed.
- Repeated the full 55-test ToolAgent suite and both TypeScript typechecks with the bundled Node **22.19.0** after the default shell's Node 25.6.1 produced an engine-version warning — passed.
- `git diff --check` — passed.

## Review limits

The real AppKit sheet was exercised by focused tests, but this dispatch did not rebuild/package the app or visually inspect its final layout in the running preview. Parent integration can perform that final packaged-surface check. The pre-existing plan-file modification is intentionally left out of this commit.

## Escape re-review verification

The reported six-character Escape literal was not present in commit `5db2b9d`: the source has the ordinary Swift Unicode escape, and the runtime button contains the single scalar `[27]`. A new behavioral test passed against unchanged production code by sending a real Escape `NSEvent` through `sheet.alert.window.performKeyEquivalent`, observing the sheet close, and receiving a nil answer.

To prove the regression test detects the reported failure, temporarily assigned the six literal characters to the button in the test only. The test then failed on all three relevant assertions: scalars were `[92, 117, 123, 49, 98, 125]`, the Escape event was unhandled, and the sheet stayed attached. Log: `/tmp/gizmate-sheet-escape-mutation-red.log`. The temporary mutation was removed; no production edit was necessary.

Final check: `swift test --filter 'AgentCoreQuestionSheetTests|AgentCoreConversationTests|AgentCoreTransportTests|HomeChatPaneTests'` — 20 passed, 0 failures, including all four sheet tests. Log: `/tmp/gizmate-sheet-escape-focused-green.log`. Only the regression test and this report changed in this verification follow-up.
