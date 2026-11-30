# Privacy Policy

**Effective date: November 26, 2026**

OpenCode Plus is a client for OpenCode servers. It does not provide a
developer-operated account, advertising, analytics, or crash-reporting service.
The app does not sell personal data.

## Where your data goes

You choose the OpenCode server that the app connects to. Prompts, chat history,
selected attachments, terminal requests, tool approvals, and workspace actions
are sent to that server when needed to perform the action you requested. The
server may then send content to whichever AI provider its owner configured.
Those servers and providers are controlled by you or their respective operators,
not by this app. Their retention and privacy practices apply to the data they
receive.

Use an HTTPS server or an encrypted tunnel. Plain HTTP is accepted for
loopback addresses used by a server running on the same device, and for
private Tailscale addresses (100.64.0.0/10 and `*.ts.net`), where the
tailnet already encrypts and authenticates the connection. It is also
accepted for private network addresses (10.0.0.0/8, 172.16.0.0/12,
192.168.0.0/16, 169.254.0.0/16, IPv6 `fc00::/7` and `fe80::/10`, and
`*.local` names), but only after the app warns that your password and
conversations then travel unencrypted on that network and you choose
"Use it anyway". The choice is stored per server and removed with it. Public
addresses and other host names stay HTTPS-only.

### Optional AI Team plugin

If you turn on the AI Team plugin for a server, the app also reads from a
Gas City supervisor you name (runs, work items, agents, pending decisions,
agent transcripts and estimated usage). Reads send no credentials. The app
keeps a cache of the last snapshot, the event cursor, view preferences and
what it has streamed of agent output, all under keys scoped to that server;
turning the plugin off or deleting the server removes them. Nothing is sent
anywhere except the supervisor you configured.

When the host runs the optional front, the app can also send actions
(answers to decisions, messages and controls for agents, run cancellation,
merge approval and merge). Each action carries a random idempotency key
and is identified on the host by your Tailscale login; the app keeps a
record of each action and its receipt under the same server-scoped keys.
The front never receives a password from the app.

## Data stored on your device

The app stores server profile metadata, interface preferences, cached server
state, downloaded voice models, unsent drafts and photos awaiting recovery, and
prompts queued while offline. Ordinary draft and pending-photo payloads use
app-private files; their metadata uses preferences. New stash attachment payloads
also use a separate app-private file store. Older inline stash payloads migrate
when Saved prompts is opened; failed migrations retain their original data.
Queued prompts and unmigrated legacy stashes can still include attachments
encoded into preferences. These local stores are not
encrypted separately from the Android app sandbox. Queue entries are bounded by
age, count, and total size. Server passwords are stored with Android secure
storage. Android backup is disabled for this app.

Imported app fonts are copied into app-private storage. They render interface
text locally and are never sent to a server. Removing a font deletes the app's
copy, not the original file.

### Optional Telegram bot

When enabled for the phone's built-in OpenCode server, the app stores the bot
token in Android secure storage and stores the allowed Telegram user ID,
polling cursor, and a bounded channel task and delivery history in app
preferences. Optional automatic setup passes a short-lived, single-use pairing
code to Telegram via a private `/start` link. Username setup keeps the entered
username in preferences while waiting for a matching private message; after
binding only the verified numeric ID is used. The bot relays private text only
from that ID. Messages are sent to the currently linked OpenCode
conversation as normal prompts. The conversation's agent replies and brief
tool-progress notices are sent to that Telegram chat. Telegram and its
infrastructure receive whatever prompt and reply text you choose to send;
Telegram's retention and privacy practices apply. The bridge does not approve
OpenCode permissions. Disabling the bridge stops polling, and deleting the
server profile removes its Telegram token and local bot settings.

### Optional QQ channels

The two QQ channels are off until you configure them, and each keeps only its
own credentials. The official bot stores an AppID and client secret; the
personal account stores the address and access token of its OneBot service.
Secrets go to Android secure storage; the allowlists, the on/off switch and the
record of what was sent stay in app preferences.

With the **official QQ bot**, message text, the agent's replies and its brief
progress notices travel through Tencent's Open Platform to the QQ chat that
asked for them. Tencent's retention and privacy practices apply to what it
carries and stores. The channel does not approve OpenCode permissions for you:
a permission the platform or the console never granted is reported in the chat
rather than retried.

With the **personal QQ account**, you can deploy LLBot into the built-in Ubuntu
from the app or connect to an external OneBot service. One-click deployment
downloads the pinned LLBot ARM64 runtime from its official GitHub release.
It generates local WebUI and OneBot credentials and keeps them in private
Ubuntu storage. LLBot authorization and QQ login records stay in that local
deployment's data directory. Its console and OneBot listener bind to loopback.
LLBot and Tencent receive the prompts and replies carried by this channel;
their retention policies apply. The runtime is downloaded on demand, not
included in the APK.

For a user-managed SnowLuma service, OpenCode Plus never downloads SnowLuma or
reads desktop QQ session files. Optional archive
verification reads only the file you select and does not transmit it. If you
confirm an import on Android, the app copies that file into its own Ubuntu,
re-checks the published SHA-256, extracts it and starts the included launcher as
a local service. The only retained vendor output is the initial WebUI access
token for this managed run. It is kept in a private Ubuntu file, is not part of
logs or status records, and can be copied to the system clipboard on request.
The helper removes it when the password changes or the run ends normally;
the app refuses to copy it from a previous run. QR codes, logs and all other
runtime output are discarded by the helper. Local discovery checks the default
loopback ports without credentials. A OneBot test sends the configured access
token to the selected service and uses read-only account/status actions; it does
not send QQ messages. After enabling the relay, prompts and replies are carried
by the OneBot service you configured and by QQ.

The optional **QQ manager agent** sends allowed channel messages and associated
task results through the built-in OpenCode server to the model you select in the
manager settings. Provider credentials stay with OpenCode; the manager stores a
reference to the selected model, not a second API key or endpoint.

The channel overview keeps a display-only account ID or bot name for a
previously verified connection. It is not used for authorization. Disabling
a channel stops its connection. Removing its configuration deletes the stored
credentials and display verification together with the de-duplication and
delivery records for that account. None of this deletes anything already sent to Telegram,
Tencent or your OneBot service.
Stopping the managed LLBot process preserves its local login state. Removing
the channel configuration does not uninstall LLBot or erase that login state.

On-device Termux setup writes a server password into the private Termux/Ubuntu
environment so that the local server can restart. Protect access to both apps
and remove that environment when you no longer use it.

On Android, the home-screen widget and the app icon's long-press menu can show
the titles of your recent and pinned sessions, and the Quick Settings tile can
show how many requests are waiting for you. These surfaces show only session
titles or a count — never prompt text, tool input, file names, or server
addresses. Removing a server clears them; disconnecting also withdraws the
long-press entries and the tile count.

You can remove a server profile in the app. You can erase all local data by
clearing the app's storage or uninstalling it. Data retained by an OpenCode
server or AI provider must be deleted through that service.

## Optional remaining-usage collector

Remaining usage is a separately installed server extension, not a built-in
OpenCode endpoint. On each screen visit, the app asks you to confirm that you
installed or trust the collector before it requests the Codex
fixed route (`/ocmn/quota/v1`)
at your saved server's exact origin using that profile's server sign-in. It never
forwards that sign-in to a different origin or follows a redirect.

The operator must authenticate the proxy route and replace the client's
credentials with a dedicated collector-only read token before forwarding to
the private collector. If explicitly configured by its operator, the optional
collector reads one selected Codex OAuth credential file on the server and
contacts the provider's fixed usage endpoint. Provider tokens are not sent to the app,
refreshed by the collector, or written to a new credential store.

The app displays only normalized core account windows, plan information when
reported, reset times and freshness. It does not receive provider tokens or an
inferred account email. Claude subscription collection is unavailable pending
a supported, permitted integration: choosing Claude sends no quota request.
The collector's legacy Claude route returns unsupported without reading Claude
credentials or contacting that provider; obsolete Claude settings are ignored.

Screen-visit quota consent and measured snapshots are kept only in memory.
Changing provider clears the old snapshot and requires fresh consent before
another supported page read. Separately, you can explicitly enable monitoring
for the exact trusted collector and provider account you just reviewed. That
monitoring consent and its rules are saved per server profile and survive app
restart; measured quota snapshots are not saved. Monitoring checks at most
three saved sources per cycle, every five minutes in the foreground or every
fifteen minutes while the existing live background service is active. Larger
source lists rotate over several cycles. Monitoring does not start that service,
and Android may stop it under its background-work limits.

Device quota alerts require a separate opt-in and a fresh reported threshold
reading. Wi-Fi-only reads and quiet hours are optional. An alert records a past
reading, not a guarantee of the current allowance. Monitoring can be disabled
from its settings; removing the server profile removes its saved monitoring
rules. Quota data is not uploaded to this project's developer. Invalid or missing
data is not converted into an estimated allowance. The provider's own privacy
and access policies apply, and its internal usage endpoint may change.

## iOS source preparation

The experimental iOS runner is for remote server control only. Its source uses
the platform secure-storage plugin with Keychain entitlements for server
passwords and declares local-network access to reach a server you select. It
does not enable Android's Termux setup, background service, notifications,
camera, local dictation or incoming-share bridges. Native Keychain, plugin and
privacy-manifest validation remain prerequisites for iOS distribution; a source
scaffold or simulator artifact is not a released iPhone app.

## Pending provider sign-in recovery

For supported servers, the app retains bounded sign-in recovery metadata per
server profile: attempt and integration IDs, method kind, mode, original origin
and project/workspace location, and recovery expiry. It does not save the browser
authorization URL, one-time code, submitted answers or provider tokens. Resume,
check, cancel and local forgetting are explicit actions. Forgetting a local
record or deleting a profile does not cancel a remote sign-in or revoke its
credentials. Failed storage writes are disclosed because they cannot guarantee
recovery after restarting the app.

## App diagnostics

Handled app and startup errors are kept in process memory only, with a maximum
of 20 entries, and disappear when the app process ends. The app redacts
authorization headers, credential-like values, URL credentials and queries,
and long token-like strings. It does not add chat messages or file contents to
these reports.

Diagnostics are never sent automatically. If you explicitly tap **Send** in
App diagnostics, the redacted entries currently shown on that screen are sent
to your selected OpenCode server with the active directory and workspace
context. Copy and Clear remain local actions.

## Microphone and local voice input

Microphone access is requested only when you start voice input. Recorded audio
is transcribed locally on the device with a downloaded speech model. The app
does not upload the recording, and voice input never sends a prompt
automatically. Transcribed text is sent only if you choose to submit it as part
of a prompt.

## Optional read-aloud

On Android, Read reply prose requires confirmation before accessing the system
speech engine. Loaded assistant prose is sent to that separately installed
engine; code blocks and tool details are omitted. Only voices marked offline
are offered, but that metadata is not a guarantee of network isolation: the
engine's own privacy practices apply. The app does not save speech input or
automatically download voices. Playback is foreground-only, can be stopped
explicitly, and is interrupted on backgrounding, chat coverage, scope changes
and audio-focus loss. People nearby may hear the audio.

## Files, terminal access, and Termux

The app reads a local file after you select it through a file or photo picker,
paste it, or explicitly take a photo. Camera permission also supports QR pairing.
Picked photos are kept locally with their original conversation until added to
a draft or discarded, including recovery after an interrupted Android picker.
The app does not request access to your entire photo library. An attachment is
sent to your selected OpenCode server only when you
submit the prompt. Files opened from a workspace are loaded from that server.

If you enable on-device setup, the app uses Termux's explicit `RUN_COMMAND`
permission to install, start, update, and interact with an OpenCode server on
your device. OpenCode can read files and run commands allowed by its host
environment. Treat access to an OpenCode server like terminal access to that
machine.

## Background mode and updates

Optional background mode keeps server events and terminals connected using an
Android foreground service with a persistent notification. It can use more
battery. The optional battery-optimization exemption is requested only after
you choose it in Settings.

While that mode is enabled and the app is backgrounded, OpenCode can also show
generic notifications when a coding session needs permission or an answer,
finishes, or fails. These notifications intentionally omit prompt text, tool
input, filenames, session titles, and server error details from the lock screen.

The app checks for updates by reading this repository's releases from the
GitHub API (`api.github.com`). That request carries the repository name and
your IP address, and nothing about your server, your sessions or the models
you configured. GitHub's own privacy terms govern it. There is no code-push
channel: an update is a new APK that you install yourself.

## Provider and agent logos

The Providers, model catalog and model picker screens show a logo next to each
AI provider, and the agent screens show one next to each coding agent. The
logos of agents and of the common providers are single-colour marks bundled
inside the app, so showing them makes no network request. For a provider
without a bundled mark, the app downloads its logo from models.dev
(`models.dev/logos`) by provider name, for example `/logos/example-ai.svg`.
Nothing about you, your server, or your sessions is sent: the request carries
only that name and your IP address, the same as loading any website. Downloaded
logos are cached on the phone and refreshed at most weekly; they are removed
with the app's data. If the download fails or you are offline, the app shows a
two-letter monogram instead.

## Permissions

- **Internet:** connect to your server, download local voice models, open links,
  and check for app updates.
- **Microphone:** capture audio only while you use local voice input.
- **Notifications and foreground service:** show the persistent status and
  privacy-safe coding alerts used by optional background mode.
- **Battery optimization exemption:** optional request for long-running coding
  sessions.
- **All files access (optional):** asked only when you open or create a
  project in your phone's shared storage (for example a folder under
  `/sdcard`), after a plain explanation. Android 11+ hides other apps' files
  in shared storage unless it is on. It lets OpenCode inside the app read and
  change files in the folders you open as projects, and nothing else is
  collected or sent because of it. It is never requested at start-up or for
  projects in the app's own project space, and you can turn it off at any
  time in Android Settings, under All files access. On Android 10 and older
  the classic storage permission is asked instead. If the server runs in
  Termux, that is Termux's own storage permission, not this one.
- **Termux command permission:** optional control of an on-device OpenCode
  server.

## Contact

For privacy questions or reports, open an issue at
[github.com/Azx8788/opencode-plus/issues](https://github.com/Azx8788/opencode-plus/issues).
