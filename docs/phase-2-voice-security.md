# STLA Phase 2: Voice interaction and security

## Implemented in this phase branch

- Administrator voice enrollment uses five separate Japanese phrases. Each phrase is captured as an independent sample before the feature vectors are averaged.
- Foreground speech input monitors short audio buffers in memory. After speech activity, a one-second quiet interval triggers turn completion.
- The recognized transcript is submitted automatically after the existing speaker-window analysis finishes. Existing administrator/guest scope checks remain in place.
- Microphone use remains foreground-only; the app does not add background recording.

## Important interaction boundary

This phase detects the end of one utterance and submits it without requiring a second send-button press. It does not yet implement an always-on conversation loop that automatically reopens the microphone after STLA finishes speaking. That requires explicit voice-conversation mode state and speech-synthesis completion handling, plus a clear user-visible stop control. It should be implemented and tested as a separate step.

The one-second detector uses an RMS threshold over microphone buffers. Device, distance, room noise, and speaking volume can affect detection. Manual stop remains available as a fallback. The detector is not a speaker-authentication mechanism; the existing voice identity checks and iPhone device-owner authentication remain separate.

## Security assessment

The inspected app architecture is an iOS client. Its current network features initiate outbound requests; no inbound server listener or remotely exposed account endpoint was identified in the inspected project tree. Therefore, rotating a password every three minutes inside the app would not protect an inbound service that does not exist and could create a false sense of security.

For local data, continue using device-only Keychain accessibility and iPhone device-owner authentication. Do not store passwords or long-lived secrets in source code, app preferences, logs, or GitHub. If a future backend or inbound remote-control endpoint is added, protect it with TLS, authenticated short-lived access tokens, scoped authorization, replay protection, rate limits, revocation, and audit logging. Token rotation should be performed by the actual token issuer/server, not simulated only in the iOS client.

## Validation still required

- Build with the project's configured Xcode version.
- Test all five enrollment prompts and cancellation/error handling on the iPhone.
- Test short pauses, ordinary speech, background noise, and quiet speech for end-of-turn detection.
- Confirm speaker analysis completes before automatic submission and that unknown/ambiguous speakers never gain administrator access.
- Confirm microphone capture stops when the app leaves the foreground.
- Test the voice OFF and quiet-context settings; no automatic microphone session should start in the background.
