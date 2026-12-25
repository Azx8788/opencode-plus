# Changelog

This project is in public alpha. Use the latest official release unless you are testing a branch preview.

## 4.1.9+75 — 2026-12-25

  * **A VPN over Wi-Fi is not treated as mobile data.** VPN metering now
    follows Android's underlying active network: an unmetered VPN is treated
    as a normal unmetered link and shows the plain voice-model download
    button, while a metered VPN or an unknown network keeps the correct
    warning. Unknown networks now say the phone cannot tell whether the
    connection costs data.

## 4.1.8+74 — 2026-12-25

  * **The Termux server password stays out of process arguments.** The
    managed server runner now reads the 0600 password file over stdin inside
    Ubuntu and exports it there; the readiness check passes curl its config
    over stdin instead of `-u`. A missing, empty or blank password file stops
    the start with exit 78 instead of running a server without its password.

## 4.1.7+73 — 2026-12-25

  * **AI Team starts on Android 16 again (issue #111).** The boundary probe
    now runs attack syscalls in a disposable child and counts a seccomp SIGSYS
    death as denied, so `io_uring_setup` no longer kills the whole probe;
    hidepid's ENOENT for `/proc/<parent>` paths is accepted only when the
    parent is proven alive, and every other boundary check stays strict. The
    arm64 engine, sandbox and probe binaries and their manifest were rebuilt
    from the updated source.

## 4.1.6+72 — 2026-12-25

  * **Node.js setup retries in safe and compatibility modes on crashing
    phones.** When Node or npm does not start normally (issue #117), setup
    tries a safe mode (OpenSSL CPU-feature paths disabled, a small V8 pool)
    and then compatibility mode (also one libuv worker). The working mode is
    saved and a small node wrapper applies it to later node/npm/npx launches.
    If every mode fails, setup stops at once and says to check Details and
    retry instead of hanging.

## 4.1.5+71 — 2026-12-25

  * **Setup can unpack archives when tar crashes.** When tar dies from a
    signal under some proot/ROM pairs (issue #117), `oc_untar` hands the
    verified `.tar.gz` to the app (`::oc unpack`), whose Kotlin extractor
    refuses path traversal, unsafe links and marker symlinks and cleans up a
    failed unpack. A step that still ends with a segmentation fault is retried
    once with `PROOT_NO_SECCOMP=1` and `GLIBC_TUNABLES=glibc.pthread.rseq=0`.
    Node.js, OpenCode, AI Team and Paseo installer archives now use it.

## 4.1.4+70 — 2026-12-25

  * **Setup downloads keep going when the download tool crashes.** When curl
    dies from a signal under some proot/ROM pairs (issue #117), `oc_download`
    now hands the pinned download to the app's own networking (`::oc fetch`),
    then retries with `curl --http1.1` and `wget`. The app verifies the pinned
    SHA-256, resumes partial files, checks timeouts, and refuses links or paths
    outside the guest rootfs (and outside an agent step's own folders). Errors
    now distinguish a crashed download tool, a failed connection and a
    checksum mismatch.

## 4.1.3+69 — 2026-12-24

  * **Linked profiles share Claude gateway preferences by agent owner.**
    Saved gateway test results and model aliases now live under the shared
    in-app Ubuntu owner key instead of the connected profile alias, so one
    linked profile sees and updates what the other saved. Reads keep falling
    back to the legacy profile key and saving never deletes it; removing a
    provider clears both.

## 4.1.2+68 — 2026-12-24

  * **Copying a multi-line selection from a virtualised code block keeps the
    source's line breaks and leaves out line-number gutters.** Line rows carry
    an invisible end-of-line marker that selection copy turns back into a
    newline, and the gutter is excluded from selection. New widget tests cover
    selection across recycled lines in `KitCodeBlock.fill`, bounded
    `KitDiffView`, `KitLogPanel` and `KitViewer`.

## 4.1.1+67 — 2026-12-23

  * **Timed-out foreground services now stop unconditionally.** The phone
    server, setup and background live services no longer call
    `stopSelf(startId)` from `onTimeout`: a later start request makes that stop
    a no-op and Android then ends the app. The server and setup services also
    leave the foreground and stop before moving revocation work to a worker
    thread.
  * **Stalled background event streams stop redialing in a tight loop.**
    Connections only reset the retry backoff after receiving bytes for 30
    seconds and ending without a stall; a 45-second silence watchdog replaces
    the old indefinite wait. Hidden apps use a 60–120 second jittered backoff
    after the first two attempts and reconnect immediately when brought back
    to the foreground.
  * **Large conversation pages keep fewer copies in memory.** A single-text
    tool result now shares its string with the stored segments, ordinary
    page reads no longer retain the whole decoded JSON tree (backup export
    opts in), the handoff reader parses a page once instead of twice, and the
    message endpoint reads `Content-Length` bodies into one bounded array
    after sending the page limit with cursors.
  * **Corrupt phone-agent owner links fall back safely** instead of passing an
    invalid profile id into the agent host.

## 4.1.0+66 — 2026-12-22

  * **Providers can turn off `prompt_cache_key`.** A new Advanced switch
    writes `compatibility.supportsPromptCacheKey` for OpenAI Chat and Responses
    providers. TokenRouter, NVIDIA and other stateless gateways reject the
    field with “requires unsupported platform state”; the switch stops it
    without changing the protocol. Chat starts off (OpenCode only sends the
    field when a package opts in) and Responses starts on. Turning it back on
    clears the override, and edits merge the compatibility record instead of
    replacing other quirks such as `streamUsage`.
  * **The same refusal is recognised in chat errors.** `prompt_cache_key`
    (and the `unsupported_feature` error type) is classified as a refused
    setting, with words that point at the switch instead of the generic
    “switch back to the previous model” hint.
  * **Subscription sign-in is back in Providers.** The provider screen has a
    “Subscription sign-in” entry that opens the server's sign-in surface.
    Sign in with ChatGPT, SuperGrok or GitHub Copilot, or add an API key for
    any provider the server offers; subscription models appear in the model
    picker. The existing custom-provider editor stays one tap away.
  * **TokenRouter is a built-in provider**, using its official opencode
    configuration (OpenAI-compatible Chat Completions at
    `https://api.tokenrouter.com/v1`). AiHubMix, Vercel AI Gateway, 302.AI,
    随想AI网关 and MaruCode are no longer shipped rows.
  * **Provider defaults follow the official docs.** 书生·端砚 is now a Chat
    Completions provider (its native OpenAI surface), while ModelScope and
    AgentRouter keep their documented OpenAI-compatible roots. Existing saved
    entries keep the protocol they were saved with and can be changed in the
    editor.

## 4.0.2+65 — 2026-12-20

  * **Provider configuration reads no longer cut off at 64 KB.** The provider
    store, backup reader and persistent server files now use a native file API
    (read, write, stat and restricted delete) instead of running `base64` inside
    a guest shell. The old path kept only the last 64 KB of output and base64
    added another third: a configuration with 171 models (about 61 KB) came
    back truncated and could not be read or saved. Reads keep the exact UTF-8
    text, check size and file identity, refuse links and path traversal, and
    cap one file at 256 KiB until a stream API exists.
  * **Model-list answers use a temporary file, not stdout.** `/models` runs in
    the server as before, but writes its answer to a random file in a dedicated
    cache directory and returns only the token and length; the app reads it
    through the native file API and removes it on success, failure and timeout.
    Large model lists are no longer cut by the shell output limit.
  * **Backups and provider saves drop base64 on transport.** The archive format
    stays compatible; only the bridge encoding is gone. Provider saves, keys
    and restored server files pass as UTF-8 text.

## 4.0.1+64 — 2026-12-18

  * **Restore provider configurations by merging provider IDs.** New providers
    from a backup are added without replacing the configuration already on the
    phone; when the same provider ID has different definitions, the choice only
    affects that provider. Existing MCP, plugin and other local settings stay
    intact. This also prevents a successful key-file restore from leaving the
    provider definitions behind.
  * Configurations without a provider field now safely receive new providers
    without replacing local settings. Each file's conflict choice applies to
    all colliding provider IDs; JSONC and unsupported formats explicitly use
    a whole-file choice instead. Invalid provider fields are never auto-merged.

## 4.0.0+63 — 2026-12-17

  * **Version 4.0.** Preview and official builds now share one 4.0 version
    line. This release merges every pending feature branch: full-screen chat
    history, the compaction audit and fork backup, Claude Code gateway
    settings, and the complete provider-key backup.
  * **Full-screen conversation history.** Chats opens as a full screen with
    search, filters and temporary chats; the app can open straight into a
    conversation, and a failed launch route never traps you on an empty page.
  * **Safe compaction.** Long-press a summary to undo it when the server
    supports exact turns. Before manually compacting, the conversation can be
    forked through its newest recorded message and verified; the status line
    and menu let you continue from that copy or roll back to it after asking
    twice.
  * **Claude Code gateway settings** are derived for OpenAI-compatible
    providers, and a Claude Code install can be retried.
  * **Audit fixes:** per-face text sizing, system font-scale compensation,
    corrupt profile/draft tolerance, and backup file names that cannot leave
    the archive staging directory.
  * **Backups now include provider keys and custom provider setup.** Provider
    API keys are files in the in-app server, not entries in Android's keystore,
    so earlier archives carried only the app's own sign-ins. A backup now also
    carries `opencode.json`, OpenCode's own sign-in file and the key files this
    app manages for built-in and custom providers, and restores them into the
    in-app server. Files that differ are resolved per file, and every write is
    read back before it is reported as restored. Restart the in-app server
    afterwards so it reloads its provider configuration.
  * Provider files are included only when the connected server is this phone's
    in-app one; a remote server's keys stay on that host. They are plain text
    inside the zip, like the other credentials.

## 0.3.52+61 — 2026-12-17

  * **Restoring a backup now puts conversations back into the chat history.**
    When the connected server supports session import, restored conversations
    appear in the current project and can be continued. Conversations the
    server cannot import are kept as read-only copies, and the result names
    each part that succeeded so a partial restore is visible.
  * Settings and credentials are resolved per key: for every differing value
    you choose between this phone's value and the archive's value. Keys the
    archive does not hold are left alone. Each write is read back and checked,
    so a write that did not persist is reported as a failure, not a success.
  * **Backups from earlier versions use the previous format and are not
    imported by this build. Export a new backup after updating.** Before
    restoring, the archive is checked against its manifest: a truncated
    download and counts that disagree with the files are refused by name.
  * The confirmation dialog now describes the per-key conflict rules instead
    of saying the archive overwrites everything. Credentials are still plain
    text inside the zip when that option is on, and the page says so.

## 0.3.51+60 — 2026-12-15

  * **Please export a new backup after updating.** Earlier versions could
    report success while saving an empty ZIP. Empty archives cannot be
    restored. Before clearing app data or changing phones, use **Backup and
    restore → Choose a backup file** to check the new archive's contents.
  * Backups now verify file and byte counts before reporting success. The app
    removes temporary copies after export and cleans up interrupted exports
    at the next launch.

## 0.3.50+59 — 2026-12-13

  * **Lucent (澄光)** is available under Settings → This app → App theme.
    Try the new light and dark palettes, offline Chinese sans type, floating
    controls and grouped settings. Switching themes keeps your text size,
    motion and haptics. Return to Appearance to restore your personal style
    and fonts.

## 0.3.49+58 — 2026-12-13

  * **Refreshing a provider's models now replaces its list.** Fetching models
    writes the endpoint's answer back to the provider, so ids it no longer
    returns are removed instead of staying enabled and failing when used. A
    read that fails also clears the stored list — a provider that changed what
    it serves must not keep advertising stale models — while the provider entry
    stays in place, so fetching again rebuilds it. Models that survive keep
    their variants, context windows and other settings the form does not edit.

## 0.3.48+57 — 2026-12-13

  * **Switch a conversation's model from Telegram.** `/model` lists the enabled
    chat models from the configured providers, marks the current one, and
    switches by number, name or `provider/model` id; `/model reset` follows the
    app default again. The choice is kept per profile and used by the next
    prompt, `/status` names the model in effect, and the command menu and
    `/help` advertise `/model`. Channels without a model picker keep `/model`
    as an ordinary prompt.

## 0.3.47+56 — 2026-12-13

  * **A complete Claude-inspired app theme.** Settings → This app → App theme
    offers Claude主题: warm ivory paper, ink actions, bundled Chinese serif
    titles and answers, quiet groups and a capsule composer. Includes a
    warm-charcoal dark adaptation. No Claude logo or source product content.
  * **One visual owner at a time.** App theme and Appearance keep separate
    settings. The theme pauses colour packs, accents, surface styles, corners,
    spacing, backgrounds, glow, glass and imported fonts; switching back restores
    the saved Appearance. Theme brightness, text size, motion and haptics have
    their own controls, with system accessibility preferences still respected.
  * **The same boundary in every app entrypoint.** Manage storage and widget
    overlays follow the selected theme too. Regression checks cover isolation,
    restart, failed saves, real transcript fonts and phone layouts.

## 0.3.46+55 — 2026-12-12

  * **Reuse a configured provider for the QQ channel manager.** Pick an
    existing model without re-entering its endpoint or API key. The manager's
    model choice stays separate from the executor's. An old independent
    configuration is kept until you save a provider model in its place.

## 0.3.45+54 — 2026-12-07

  * **Refresh the official Android project guide.** The introduction now covers
    signed APK downloads, using saved OpenAI providers in Claude Code, current
    chat and channel features, and which previews are not in the release.
    This build has no runtime changes from 0.3.43+52.

## 0.3.44+53 — 2026-12-07

  * **Manual compaction saves a verified copy first.** Continue from the copy
    using the chat status line or conversation menu without changing the
    original. The copy links back to the compacted conversation.
  * **Rolling back is separate from opening the copy.** Long-press the latest
    completed summary to roll back. After two confirmations, the compacted
    conversation, its subagent sessions and any messages added to it are
    permanently deleted. A summary without a copy uses the server's Undo when
    supported, or explains why it cannot be undone.
  * **Exact compaction on the opt-in OpenCode 2.1.1 server preview.** Add
    one-time summary instructions and keep the last 0–100 complete turns
    (default: 1). Stock servers use standard compaction with the same
    copy-first guard. The preview does not replace the installed server.
  * **One app text-size setting.** Settings → This app → Appearance controls
    app text size. The font library still selects, imports, previews and
    removes fonts. Android's system text scaling continues to apply.
  * **Long-press the summary text or a turn's empty space.** Copy a summary
    from its expanded text as well as its heading, and open a turn's actions
    without having to hit its text.
  * **One unreadable server record no longer deletes the rest.** `oc.profiles`
    was read as a whole; one bad row turned it into "no servers saved" and the
    next save wrote that back. Rows are read one at a time now, and rows this
    build cannot read are written back untouched.
  * **Unreadable drafts survive ordinary edits.** Readable drafts stay usable;
    unreadable records are written back and their attachment files are kept.
    Privacy settings can explicitly clear even a broken draft index, while
    removing one server preserves drafts owned by the others.
  * **A conversation id cannot name a path outside a backup.** The backup's
    file name now filters server-supplied ids into a single path segment, so
    path separators cannot turn a conversation label into a filesystem path.

## 0.3.43+52 — 2026-12-07

  * **Use OpenAI providers in Claude Code.** Both Chat Completions and
    Responses are translated on the phone, including streamed text and tools.
    Providers with a native Anthropic endpoint can still use it directly.
  * **Pick a model the active provider serves.** Claude Code's chat picker
    uses the enabled models saved with the provider, not its built-in catalog,
    and new chats preserve the person's choice instead of forcing the default.
  * **Less work while a reply streams.** Adjacent Claude Code text updates are
    applied together and transcript observers are notified once per batch.

## 0.3.42+51 — 2026-12-06

  * **Retry a Claude Code install after cancellation.** The install and check
    lock no longer depends on shell cleanup, so a stopped installer does not
    block the next attempt.
  * **Recover when a download server refuses to resume.** The installer tries
    one fresh download without replacing the partial file until the new copy
    passes its checksum. Setup distinguishes a busy lock, a failure to start
    the installer and a download that could not finish.

## 0.3.39+48 — 2026-12-06

  * **Use an OpenAI-compatible provider with Claude Code.** Provider setup now
    derives an Anthropic base address locally, keeps manual edits, and tests
    candidates only when asked. The probe walks 404 → 401 → 200, remembers the
    working address and auth header, redacts credentials, and reports every
    failed attempt instead of silently falling back.
  * **Map the site's real models.** Opus, Sonnet and Haiku aliases default to
    the selected model. Anthropic-shaped `/v1/models` enables Claude Code's
    gateway discovery; OpenAI-shaped lists keep it off and use the app picker.
  * **Phone-friendly gateway settings.** Claude Code gets one auth variable,
    nonessential traffic disabled and a ten-minute API timeout. An advanced
    switch can disable the attribution header for whole-request caches. proot
    injects the saved environment at launch without putting keys on the command
    line. Third-party thinking, caching and tool behavior is called out as not
    guaranteed by a successful probe.

## 0.3.38+47 — 2026-12-06

  * **The new conversation screen now offers ways to start.** Under the
    question field, a "Ways to start" line offers prompt ideas for the chosen
    folder: explanations and checks for an existing project, small projects to
    build in an empty one. The first is featured in the accent; a tap fills the
    field and never sends, and the row steps aside as soon as you type.

## 0.3.37+46 — 2026-12-05

  * **A clearer way to start a conversation.** The empty conversation's
    starter suggestions now sit under a quiet "Ways to start" label, and the
    most relevant one is featured with the accent tint and a small mark while
    the rest stay neutral. With the keyboard up, or in a short window, the
    label steps aside so the composer keeps its room; the row still scrolls
    and a tap only fills the composer.

## 0.3.36+45 — 2026-11-30

  * **A phone chat header that leaves room for the conversation.** The project,
    branch and hand-off origin share one line on compact windows instead of
    stacking into several rows. The phrase-chip row no longer takes a fixed
    slice of a phone's composer area.
  * **Export the whole conversation in one tap.** The conversation menu now
    opens a TXT export that loads every older page from the server, keeps the
    current chat untouched, and writes oldest to newest. You can export only
    model replies, choose individual messages, or include reasoning and tool
    steps. Attachments are named, not embedded.
  * **A document view made for long screenshots.** Chat is a reversed list:
    its downward scroll capture ends at the newest message immediately. "Full
    conversation" opens the same messages oldest first in a normal document,
    with Android 12+ scroll-capture support, so the system's Capture more /
    Scroll capture can continue downward through the history.

## 0.3.35+44 — 2026-11-29

  * **A font library for the whole app.** Settings → This app → App font
    saves multiple local TTF, OTF and TTC files. Pick any saved font to
    change the app’s text, including chats, settings, code and the terminal.
    The last release’s imported font and selection carry over automatically.

## 0.3.34+43 — 2026-11-29

  * **Choose a chat font.** Settings → Conversations → Chat font previews
    the default, serif, monospace or a local TTF, OTF or TTC font. The font
    applies to message prose, not code or app controls, and the app keeps
    its own copy until you replace or remove it. Inspired by
    [RikkaHub's chat font settings](https://github.com/rikkahub/rikkahub/blob/c08d720036857445038249220a9168009e3160a0/app/src/main/java/me/rerere/rikkahub/ui/pages/setting/SettingPreferencesUIPage.kt).

## 0.3.33+42 — 2026-11-29

  * **Long command output stays available.** The transcript still shows a bounded
    preview, but output over 200 lines or 20000 characters now opens in the full
    reader instead of silently losing its tail. The action remains available
    when an expanded streaming preview grows past those limits; full output
    keeps the existing credential masking.
  * **Test, then build, then publish.** Flutter analysis and regression tests
    must pass before native checks, and both must pass before APK packaging.
    Successful `main` builds now publish a signed official release automatically,
    not a rolling prerelease. The skip-tests switch is removed; reused versions
    and missing official signing credentials fail closed.

## 0.3.32+41 — 2026-11-26

  * **The answer to "when is the agent done" is no longer a flag.** A turn now
    carries its own id, session, delivered message ids and outcome. The update
    at 350 ms and the finish at 500 ms used to read the same `running` boolean;
    a queued prompt starting the next turn between them made both return early
    and the answer was dropped. Seven timings around that window are now
    tests, and each one delivers the answer exactly once.
  * **Tasks are recorded, separately from their delivery.** A durable ledger
    holds id, conversation, session, status, result, error and delivery state,
    with transitions checked in one table. "The agent finished" and "the person
    was told" are two fields, and the manager page shows a completed task whose
    message the platform refused as 未送达 rather than as done.
  * **A manager agent, off by default.** A separate model reads each channel
    message and decides what the person sees. Its tools are `submit_task`,
    `send_message`, `get_task_status`, `get_task_result`, `cancel_task`,
    `list_tasks` and `stay_silent`; none of them takes a recipient, so a
    confused model cannot address another chat. It cannot approve a permission,
    create a session or send a file.
  * **The manager can be wrong without taking the channel with it.** With it
    off, channels relay as before. With it on but unreachable, the same relay
    runs as a fallback — a broken manager degrades, it does not disconnect.
  * **`/stop` closes the turn before aborting**, so an answer that arrives
    afterwards is not delivered; a correction is acknowledged as 已并入当前任务
    instead of the same 已转发 a new task gets.
  * **Status is per account, not per first conversation.** `isRunning`,
    `waitingPermission` and `queuedCount` aggregate every conversation; reading
    one arbitrary runtime showed a channel card somebody else's state.
  * **Covered by tests.** 755 in total; the new suites pin the seven timings,
    the task state machine and its persistence, the manager's wire format and
    tools against a loopback server, and the fallback path.

## 0.3.31+39 — 2026-11-26

  * **Three message channels, one engine.** Settings → Conversations → Message
    channels lists Telegram, an official QQ bot and a personal QQ account, each
    on its own page: state, a real connection test, removal, and a table of what
    the platform will refuse before it refuses it. All three share the
    allowlists, the "one conversation per chat" rule and the delivery ledger, so
    what is true of one channel is true of the others.
  * **Official QQ bot** (Tencent Open Platform, v2 API). AppID and client
    secret; a gateway WebSocket with heartbeat, seq and resume; passive replies
    that respect the platform's 5-minute, five-reply window — the fifth slot is
    held for the final answer, so a progress note cannot spend it. Private
    chat, group and channel messages arrive as ordinary prompts. A permission
    the console never granted is reported in words instead of being retried.
  * **Personal QQ account through an implementation you run yourself** —
    LLBot, NapCat or SnowLuma, all over OneBot 11. The access token travels in
    the Authorization header and never in the URL, a self_id mismatch
    disconnects rather than guesses, and every segment array is checked for
    status and retcode. None of the three is bundled with this app, and hosting
    any of them under Android/PRoot is not supported.
  * **Delivery is recorded, not hoped for.** Each outbound message is planned,
    sending, delivered, deferred, failed or unknown, with bounded retries. A
    retry never re-runs the agent, and a message whose fate is unknown is
    labelled unknown instead of being sent a second time.
  * **The privacy policy now names the QQ routes.** It says what stays on the
    phone (credentials in secure storage, allowlists and delivery records in
    preferences), what leaves it (the words you send and the agent's answers),
    who receives them (Telegram, Tencent, or the LLBot you run), and that
    deleting a configuration removes local records only.
  * **NapCat and SnowLuma are offered next to LLBot.** All three speak OneBot
    11, so the page asks which one you run and then names the right ports: 3001
    for a forward socket, 6099 for NapCat's console, 5099 for SnowLuma's. The
    choice is stored, and a configuration written before it existed reads as
    LLBot forward.
  * **The bot can dial the phone.** Reverse WebSocket: this app listens on
    8082 and the protocol implementation connects in, which is the direction
    that works when the PC has no inbound port. The listener refuses to start
    without an access token, compares it in constant time, accepts the bearer
    header or `access_token` query parameter, and keeps listening after a peer
    drops instead of tearing the port down.
  * **Groups are chosen, not typed.** "Choose from the bot's groups" calls
    `get_group_list` and writes the selection into the allowlist; a failure is
    reported in words rather than shown as an empty list.
  * **What was learned from them is written down**, including where the sources
    live now that both official repositories are gone:
    `docs/CHANNELS_PRIOR_ART.md`. Nothing from NapCat, SnowLuma or AstrBot is
    bundled; their licences are recorded in the third-party notices.
  * **Telegram moved onto the same engine without changing behaviour**: same
    preferences, same allowlist, same `/status`, `/stop` and `/new`, and the
    nine existing relay tests pass untouched.
  * **Covered by tests.** 109 channel tests — the engine, policy, inbox and
    outbox, all three providers against local mock servers, the reverse socket
    with its token refusals and reconnects, and the settings pages driven in
    both languages.

## 0.3.29+37 — 2026-11-24

  * **Import: the other half of the backup.** Settings → This app → Backup and
    restore now reads a zip back. The file is unpacked into the cache and shown
    — taken when, by which version, how much of it — before anything is
    written, and each part can be left out.
  * **Settings and credentials go back where they came from**, key by key. A
    value in the archive wins; a key it does not mention is left alone, so a
    setting added after the backup keeps its current value. Nothing is deleted.
    Restart the app afterwards: settings and the Telegram relay are read at
    startup.
  * **Conversations come back as a read-only shelf**, not as server sessions.
    OpenCode owns its store and its schema; a wrong write there breaks the
    server rather than the archive. *Restored conversations* lists the
    archives, their conversations, and the words of each — selectable, with
    nothing that could be sent. Importing the same file twice replaces its
    copy instead of piling up a second one.
  * **A file that is not a backup says so by name**: no manifest, a different
    kind of zip, a format from a newer app, damaged, or empty. A zip bomb is
    stopped by two ceilings (20 000 entries, 512 MB), and a name with `..` or
    an absolute path is skipped rather than written.
  * **The unpacked copy is deleted** when the page closes or the restore ends.
    It holds the credentials in plain text, and a second copy in the cache is
    exactly what a backup is supposed to prevent.
  * **Covered by tests.** 19 rules tests (round trip, format refusals, merge
    semantics, the shelf, message shapes), 8 flow tests for the controller, and
    the page driven end to end in both languages.

## 0.3.28+36 — 2026-11-23

  * **Backup and export: one zip with everything a lost phone would take.**
    Settings → This app → Backup and export writes the settings, the
    credentials (Telegram bot token, provider keys, saved server passwords) and
    the conversations you choose, into a single file saved through the system
    picker. "Clear storage" and a reinstall delete all three at once; this is
    the copy taken before that happens.
  * **You decide how much history.** 7, 30, 90 days or everything. A
    conversation counts when it had activity inside the window, even if it
    started long before, and whole conversations are kept so a long chat stays
    readable. Text only drops tool calls, their output and attachments —
    roughly an order of magnitude smaller on agent-heavy sessions.
  * **The archive explains itself.** `manifest.json` records the format, the
    app version, the window and the counts; `README.txt` says what is inside,
    that the credentials are plain text, and what can be restored today. The
    file name carries the date and the window, and `-private` marks one that
    holds credentials.
  * **Read from the app's own data plane.** Conversations are read through the
    same gateway the chat screen uses and stored as the server's JSON, so the
    archive does not depend on OpenCode's on-disk schema and works against a
    remote server too. An unsupported connection says so instead of writing an
    empty chat folder.
  * **Covered by tests.** The window rules, the text-only trim, the file
    names, the archive's contents and a whole backup against a fake
    destination run in `test/backup_export_test.dart`; the page itself is
    rendered in both languages in `test/backup_page_widget_test.dart`.

## 0.3.27+35 — 2026-11-21

  * **Telegram relay: run the phone's agent from your private chat.**
    Settings → Conversations → Telegram bot connects one allowlisted Telegram
    account to the OpenCode server on this phone. Text sent to the bot becomes
    an ordinary agent prompt; the agent's progress notices and final reply come
    back to the same private chat. `/status`, `/stop` and `/new` report and
    steer the bound conversation. Only that account's private chat is accepted.
  * **The bot starts working without extra chores.** Enabling it claims the
    token for long polling — an old webhook is removed and the command menu is
    published — so a bot left by another setup no longer sits there connected
    but deaf. A token still held by another poller is reported as a conflict.
  * **Failures are readable, not silent.** The settings page and `/status` show
    the reason in words (invalid token, another poller, rate limit, network)
    instead of an unexplained retry, and "verify token" reports the bot's
    username plus whether the private chat is reachable yet.
  * **The relay is covered end to end.** A test drives the shipping bridge
    against a local stand-in for the Bot API: allowlist, dispatch, session
    binding, `/status`, `/stop`, `/new`, conflict reporting and the reply
    direction all run for real. The bot token stays in Android secure storage
    and is deleted with its server profile.

## 0.3.26+34 — 2026-11-21

  * **Shizuku: Android commands from the phone, under your control.**
    Settings → Shizuku turns on the app's own broker and reports the
    authorization that actually exists — a grant revoked in the manager is
    shown as revoked, not read from a stale cache. Commands run in a
    UserService the app binds itself, as uid 0 or 2000. There is no hidden
    ADB or root fallback, and nothing runs while the switch is off.
  * **Two gates, not one.** Read-only queries (`id`, `getprop`, `ls`, `cat`,
    `dumpsys -l`, `settings get`, `pm list`) may run directly when direct
    read-only is on. Writes and service starts are yellow; deletes, stops,
    uninstalls and privilege changes are red and wait for a system overlay
    with a countdown. Without the overlay permission the command is refused,
    not executed.
  * **Advanced mode is explicit.** After a confirmation, yellow, blue and
    green commands skip the overlay; red still opens it, with a fixed
    three-second wait before “Allow once”. A timeout denies the command.
  * **Cancelling a command cancels its process group.** Every run starts
    through `setsid`, and cancel or timeout signals the group and reports
    whether the processes are gone. “Cancelled” is never claimed when
    termination was not confirmed.
  * **“Unconfirmed” is its own outcome.** Each operation is written to a
    durable journal before dispatch, so a lost reply, Binder death or an app
    restart reports the result as unconfirmed and never resubmits the
    command. Journal and output are bounded: a full history refuses new
    commands instead of dropping records.
  * **The AI bridge stays on the phone.** The built-in Ubuntu reaches the
    broker over a private Unix socket that only the app's own UID can open,
    with bounded frames. There is no network listener and no credential in
    the model's context. Under the Landlock sandbox the bridge reports
    itself unavailable instead of pretending to connect.
  * **Receipts you can read.** Chat and the settings page tell a refusal, a
    confirmation timeout, a command that never ran, a cancellation, a
    failure and an unconfirmed result apart, in English and Simplified
    Chinese. The agent is told which one happened and is not invited to
    retry a refusal.
  * **Third-party.** Adds the Shizuku API/Provider 13.1.5 (MIT); the Shizuku
    manager application is not bundled. Requires Shizuku v11 or newer, or
    Sui, plus the overlay permission for red commands.

## 0.3.25+33 — 2026-11-17

  * **A visual local-usage dashboard.** Activity heatmap, lifetime overview,
    7/30/90-day and all-time token cards, a selectable usage chart and model
    ranking replace the long spending report. Theme, typography, background
    and surface preferences are unchanged. Costs, budgets, provider filters
    and tool reliability remain available under exact usage details.
  * **Measured rather than invented.** Input includes cached input once;
    reasoning is included in output. Daily/monthly bars use bounded server
    aggregate reads, two at a time, with caching and stale-request guards.
    Missing buckets stay unknown, and longer periods disclose grouping.
    Model request counts are not called message counts; unavailable request
    source breakdowns are explained. Main-app launches are counted only from
    this update onward, separately from server/project usage.
  * **Memory you review before it is saved.** Settings → Conversations →
    Memory keeps global and per-project memories encrypted on this phone.
    Ask AI to summarize the current conversation, or add one yourself. The
    `oc-ui` MCP `memory_write` tool only proposes entries; nothing is written
    until you preview, edit and select them. Disabled or deleted memories stop
    being sent with later messages. There is no background extraction,
    separate summary request or automatic save.
  * **Reply timing, cache hits and request timelines.** Every reply footer
    adds the final request's cache-hit rate to elapsed time, steps, speed and
    context. The conversation menu opens per-reply and whole-conversation
    elapsed breakdowns, plus a model-step request timeline; Local usage adds
    a cross-session timeline of acknowledged sends. Recorded phases use
    server timestamps only. A streaming window without text boundaries stays
    unclassified rather than being guessed as output, and unreported cache
    data stays unknown.
  * **Task-first timelines and live statistics.** Chat and Usage share a
    tree/Gantt view with zoom, history and task details. User tasks, message
    turns, subagents and model calls are counted separately; uncertain
    associations remain pending. An app-owned OpenCode V2 plugin records
    bounded timing and usage metadata. Reply duration and steps update while
    work runs; speed requires matching reported tokens and generation times.
  * **Search providers have their own configuration page.** Settings → Agent
    → Search provider opens a full-page editor matching the existing provider
    configuration style, including Tavily and other native OpenCode search
    services. Save your credential, explicitly enable the provider, then test
    a real search. Saving does not select it automatically, and failures do
    not switch services. Search setup no longer opens the retired combined
    Providers and MCP page.
  * **Folding keeps reasoning reachable.** Collapsed process cards retain the
    latest steps and a reasoning entry. Reasoning-body folding remains
    independent, and manual process expansion or collapse is retained.

## 0.3.24+32 — 2026-11-16

  * **Prose and process are separate.** Consecutive thoughts and tool calls
    now sit in one collapsible card, including a lone thought or command.
    Running work stays visible, shell output has a bounded inset preview,
    and finishing a reply no longer hides or reorders its prose. The cards
    use the app's existing theme, background and surface preferences.
  * **Measurements under every reply.** Elapsed time, model steps,
    generation speed and the final request's context/cache usage have their
    own compact row, independent of timestamps. Tap for exact reported
    totals. Tool waits are excluded from measured generation speed; missing
    timing or usage is never guessed. Live events and refetches retain the
    server's first-token, streaming and reasoning timestamps.
  * **Switch named keys by long-pressing a model.** The conversation model
    picker, the provider's model tab and the model-checks page now offer
    "Switch API key". The list shows key names and checks the saved selection;
    the header makes clear that the key applies to all models of that provider.
  * **The default stays explicit.** The last selected key is retained across
    app restarts; a newly added key becomes selected. There is no automatic
    rotation or fallback. Switching keys does not switch the model or lower
    its reasoning level, and reload failures remain visible.

## 0.3.23+31 — 2026-11-16

  * **Several named API keys per provider.** A saved provider keeps a list of
    keys with names you choose. Tap a saved key to use it, rename it, or remove
    one you no longer need. Names and paths live in app settings; the keys
    themselves stay in owner-only files on the server, and only the selected
    key is referenced by `opencode.json`. An older single key file is shown as
    "Default" and can be renamed or kept beside new ones.
    Older plaintext keys are preserved when adding a second key. Renaming a
    saved key changes only its name, not the provider's active key or models.
  * **A new provider's first key becomes a named key.** Saving a typed key now
    writes it to the same private per-provider folder instead of leaving a
    plaintext value in the provider settings.
  * **Shipped providers you do not use can be hidden.** A built-in row that was
    never configured is only a starting point, so it is hidden from this list
    rather than pretending to delete a server entry that does not exist. The
    "show hidden providers" row restores them; configured providers keep their
    real delete, confirmed and backed up. Every provider row now has a visible
    Actions button; even an entry whose shape cannot be edited can be removed
    safely by ID without rebuilding its settings.

## 0.3.22+30 — 2026-11-16

  * **One compact reasoning-level menu.** The separate custom-level group and
    repeated paragraphs are removed. Standard levels are sorted from lowest
    to highest, followed by any existing named modes. The selected level's
    checkmark updates immediately; unknown or disabled choices are not
    silently substituted with Default.
  * **Save semantics stay honest.** An additional request level shows one short
    explanation after selection, not under every menu item. It is still saved
    and confirmed in the server catalog before applying it to the conversation.

## 0.3.21+29 — 2026-11-16

  * **A persistent, visible Max choice, not an automatic downgrade.** On the
    built-in server, models advertising `reasoningEffort` now offer missing
    levels under "Custom reasoning levels" in the model picker. Apply saves a
    real model variant, reloads the current project and confirms the catalog
    before changing the conversation. These are explicit request overrides;
    a provider may still reject or ignore a level it does not support.
  * **Editing a provider no longer erases its reasoning configuration.** Save
    and Fetch models keep existing variants, model aliases and reasoning
    capabilities. A metadata refresh no longer silently lowers a chosen Max.
  * **Configuration reload reads the live file.** New server starts no longer
    freeze the provider file in `OPENCODE_CONFIG_CONTENT`. A server running
    before this update needs one restart after its current work finishes.
  * **Behaviour tests cover the visible choice and persistence.** Menu → Max
    → save → refreshed catalog → session API, failed saves, provider edits and
    missing metadata are tested without making paid provider requests.

## 0.3.20+28 — 2026-11-16

This unreleased candidate only handled unavailable variants. Its automatic
downgrade approach did not solve missing Max choices and is replaced above.

  * **A reasoning level that disappears no longer breaks the next prompt.**
    Catalog refreshes and sends reconcile the current conversation's variant
    against the model it actually uses. If a provider configuration removes
    `Max`, `xhigh` or another level, the model stays selected and the next send
    uses its default instead of failing with `VariantUnavailableError`.
  * **Provider and model update events refresh the catalog.** Already-running
    conversations are corrected before their next turn; an error that races a
    refresh is recognised and repaired before retry.

## 0.3.19+27 — 2026-11-15

  * **A thought can stay in the transcript.** The transcript's "Reasoning"
    switch (`/thinking` in the chat, or the display switches) no longer only
    expands a thought while its turn runs: with it on, a finished turn keeps
    each thought as a block of its own, expanded, instead of folding it into
    the work line the moment the turn ends. Tool calls still fold; with the
    switch off nothing changes.

## 0.3.18+26 — 2026-11-15

  * **Consolidate all development branches without dropping their history.**
    Keep native AI Team startup and safe credential writes, Claude gateway
    configuration and model selection, current agent pins, SAF directory
    grants and cursor projections, Chinese native copy and release tooling.
  * **The manifest test uses XML 7's current namespace API.** `namespaceUri`
    replaces the deprecated `namespace` argument that stopped static analysis.
  * **CI checks all native regression tests before building the release APK.**
    Storage, guest-file writes, server-password writes and engine traces are
    tested together, while Flutter analysis and tests remain mandatory.
  * **Version tooling retains both branches' features.** Strict pubspec parsing,
    build/patch/minor/major bumps, `--set`, `--dry-run` and changelog syncing.

## 0.3.17+25 — 2026-11-14

Selective ports from upstream 2.1.1–2.1.5, keeping this tree's Termux phone
engine and two-locale/branding cuts.

  * **Claude Code 2.1.319, Codex 0.167.0, Node.js 24.22.2.** Same pins upstream
    qualified for Paseo 0.11.2; 2.1.319 is needed for the browser redirect
    below. Earlier Claude pins stay accepted for phones that have not updated.
  * **A lapsed Claude Code sign-in says so.** A failed-turn reply that arrives
    in pieces ("Failed to authenticate: OAuth session expired…") is now read
    while it streams, becomes an error row, and the prompt banner says
    "{agent} needs you to sign in again" with a Sign in action. The agent's
    own sentence stays under Details.
  * **Signing in needs no pasted code.** Claude 2.1.319 hands the browser a
    redirect back to a port on this phone; the sign-in screen keeps that page
    in memory so "Open sign-in page" reopens it. Paste remains only for a
    printed fallback page that shows a code.
  * **A file manager reads real names, sizes and types.** The SAF provider now
    answers exactly the columns a client asks for, in that order. It used to
    return its default columns instead, so a client that reads one column at a
    time (Android's DocumentFile) read the document id as the MIME type and
    every directory as a file. Tests cover roots, documents and children,
    including a folder tree opened through a granted tree URI.

## 0.3.16+24 — 2026-11-14

Choosing a relay's model in the new-chat Model row saved the provider, but a
conversation could still start on the agent's old CLI pick ("Opus 5.5"): the
start passed the app's remembered model, not the one the settings file names,
so the relay was asked for a model it does not serve and the turn stalled.

  * **The gateway's model wins at start.** When Claude Code's settings file
    names a gateway, its `ANTHROPIC_MODEL` is the model the conversation
    starts on; the agent's own stored pick is used only without a gateway.
  * **Saving a provider keeps the pick in step.** The provider sheet now
    stores the chosen model as the agent's model too, and removing the
    gateway clears it, so later turns and the chat header agree with the
    relay.
  * **The Model row shows the relay's model.** It reads the settings file
    instead of the agent's catalogue: "Choose a provider" before one is
    saved, the chosen model's name after.

## 0.3.15+23 — 2026-11-14

Claude Code's Model row in a new conversation listed the agent's own catalogue
("Opus 5.5"), so the conversation never named a third-party relay's model: the
provider was only reachable from the sign-in page, and the row could not say
which provider served it.

  * **The Model row asks for the provider first.** With Claude Code chosen,
    tapping Model lists the providers already saved in Settings, then that
    provider's enabled models. Choosing one writes its address, key and model
    into Claude Code's own settings file, which is what routes the
    conversation through the relay.
  * **The row shows the relay's model.** After saving, the value is the chosen
    provider model by its readable name, and "Choose a provider" before one is
    saved — never the agent's own default.
  * **Saving re-reads the agent rows.** A settings file with a gateway and a
    key is Claude Code's sign-in, so the card and Start agree with the file
    immediately.

## 0.3.14+22 — 2026-11-13

  * **Private storage can be selected by a file manager.** The SAF root now
    advertises parent/child checks, so Android's directory picker does not hide
    it from MT's Add local storage flow. Tree URI checks use canonical paths
    within the granted directory; sibling prefixes, traversal and symlinks
    cannot escape a subdirectory grant or the app's private files directory.
    Android 12 regression tests cover the root flags and framework tree-URI
    queries, reads and writes. The package id and storage permissions are unchanged.

## 0.3.14+19 — 2026-11-15

A Chinese interface had English notifications, the documented way to build
and to raise the version did not exist, and the product still called itself
OpenCode Mini on the launcher and in its own texts.

  * **A Chinese phone now gets Chinese notifications.** Every notification,
    widget, Quick Settings tile and launcher shortcut draws its words from
    `res/values*/strings.xml`, not from the Flutter catalogues, and the
    native side shipped English and Arabic while the app shipped English and
    Chinese. The approval sheet in the shade — "Allow once", "Reject", "Run
    …?" — was English on a Chinese phone. `values-zh` now carries all 148
    native strings, `NativeStrings` selects only languages that ship copy,
    and a test fails if the two lists or the format arguments ever drift.
  * **The version moves the way README says it does.** `tool/bump_version.dart`
    (and `tool/build_apk.sh`) were described in README but never committed;
    `OC_VERSION_CODE`, which README says CI sets, was read by nothing. The
    scripts exist, Gradle honours the variable, CI sets it from the run
    number, and a test holds that contract — two CI builds of one commit can
    once again install over each other.
  * **The name matches the product.** The launcher label, the task switcher,
    About, crash reports, MCP authorization pages inside the Linux and the
    generated `AGENTS.md` say OpenCode Plus. The application id stays
    `com.azx8788.opencode.mini`, so this upgrades in place. Start-a-run
    markers written by earlier builds are still recognised, so a rename does
    not orphan pending planning requests.
  * **CI runs the whole test suite**, not a hand-picked list that had stopped
    covering what was added after it was written.
  * **MT Manager can add the app's private storage.** Restore the SAF fixes
    from `fix/saf-storage-tree-access` and `fix/storage-provider-projection`,
    which were absent from the quality-audit snapshot. The root advertises
    directory grants, validates descendants, and preserves requested cursor
    columns. Both the picker root and its folder use the app's current label.
    Manifest discovery and Android tree-URI regression tests guard the fix;
    the native suite must pass before CI builds the downloadable APK.
  * **The widgets and scheduled prompts speak Chinese too.** The first pass
    translated `strings.xml` (148 names) and stopped there, while
    `widget_v2_strings.xml` (63), `scheduled_prompts.xml` (7) and the two
    one-line files stayed English, so a Chinese home screen still showed
    "Allow once" and "Needs you". All 220 native names now have a
    `values-zh/` counterpart, and the pairing test walks every copy file in
    the folder instead of just `strings.xml`.
  * **`tool/build_apk.sh --patch` no longer fails after bumping.** It passed
    its own flags on to `flutter build`, which rejects `--patch`; the version
    had already moved by then. A test now holds that line still.
  * **A long-form guide to the repository ships with it**:
    `docs/PROJECT_OVERVIEW.md`.

## 0.3.13+18 — 2026-11-13

Choosing a provider for Claude Code wrote its address and key into the agent's
settings file, but the app still showed "Sign in with Claude Code": the
endpoint was read from the file while the sign-in answer came only from the
account probe. A saved gateway and an account were two different answers to
the same question, so the sheet could send a person back to Sign in forever.

  * **A saved gateway is the sign-in on every screen.** A settings file with a
    base URL and a token is signed in, account or no account — the same rule
    the status probe applies. The sign-in page, the agent row and the phone
    check all read that one answer, and a gateway is never asked for an
    account on top of it.
  * **Selecting a provider goes on to the conversation.** The rows are read
    again after the write, and the agent is chosen when it is ready; when a
    stopped host keeps the page, its main action is "Use Claude Code", not
    "Sign in".
  * **A row that lags one scan behind the file still lets the agent be
    chosen**, and the sheet says "Checking sign-in…" whenever that read is
    running instead of offering Sign in over an answer still being read.

## 0.3.13+21 — 2026-11-13

A saved gateway is a sign-in on every screen, and a gateway's own rules about
its address, its key and its model names are followed instead of one
gateway's.

  * **Saving a gateway goes to the chat.** A settings file with a base URL
    and a key is this agent's sign-in, by the same rule its status probe
    applies. The sign-in page, the row and the phone check all read that one
    answer; none of them sends a person back to the account page on top of a
    working endpoint.
  * **The saved address loses its version segment.** Claude Code appends
    `/v1/messages` itself, so `https://host/v1` became `…/v1/v1/messages`.
    The strip is in the merge rule and is idempotent, and the probe asks the
    same URL Claude Code will.
  * **The key goes into the variable the gateway accepts.** A gateway that
    refuses `Authorization: Bearer` and accepts `x-api-key` gets
    `ANTHROPIC_API_KEY`; one that accepts Bearer gets `ANTHROPIC_AUTH_TOKEN`.
    Only one is written, and the names are never normalized.
  * **Every model tier points at the gateway's own name.** `claude-opus-4-7`
    starts with `claude-` and is not a name this build knows; leaving a tier
    at a built-in name asked the gateway for a model it never listed.
  * **A refused turn offers the endpoint, not the account page.** A 401 or a
    404 from a gateway ends in "Reconfigure gateway", which opens the
    provider sheet the person configured it in.
  * **Three log lines instead of a guess.** `endpoint read` (path, mtime,
    size, `env` key names, which variable holds the key), `endpoint write`
    (whether the address was stripped, which variable was written) and
    `sign-in state` (every recomputation, with a warning when the file says
    configured and the screen says signed out). Key values never appear.
  * **Reports, advisories and release pages name this repository.** The
    problem-report form opened the upstream project's issues, and the release
    check trusted the old slug; both point at `Azx8788/opencode-plus` now, and
    `test/repository_links_test.dart` fails if any of them drifts again.

## 0.3.13+17 — 2026-11-10

Every model was effectively 200K tokens, the log could only be read with a
cable, and the app's own files were invisible to a file manager.

  * **A model's context window is now the model's own.** The provider form
    reads the window the endpoint states (`context_length`, `context_window`,
    `max_context_length`, `max_model_len`, `max_input_tokens`, or a nested
    `limit.context` — gateways spell it every way there is), offers one-tap
    presets for the models that are ticked, and a dialog on any single row.
    The number is written per model into both config dialects as
    `limit: {context, output}` and read back when the provider is opened
    again. Left empty it writes nothing, which is the honest default: a
    window the app invented either compacts early or overflows the request.
  * **A conversation can change it too.** The model picker's row menu writes
    the window into the entry the provider was added with and asks the server
    to re-read its config, so the next reply uses it — without a restart and
    without touching anything else in the entry. It is offered only for the
    server whose config the app can write.
  * **The log mirrors to shared storage.** With "All files access" granted,
    every line is also appended to `/storage/emulated/0/OpenCodeMini/logs`,
    one JSON object per line, one file per day, the same seven-day window and
    eight-megabyte cap as the private copy. The private copy is always
    written; the public one is best-effort and never affects it. Granting
    access mid-run starts the mirror without a restart.
  * **The app's private storage opens through the system picker.** A
    DocumentsProvider exposes the app's files directory read and write, so a
    file manager the person authorizes can browse, open, copy, rename, create
    and delete everything under it. Every document id is canonicalized and
    refused when it leaves the directory. A warning before the first open
    names what the tree contains: server keys, API keys and sign-in tokens.
  * **App diagnostics shows where the log is.** The page lists the private
    and public folders, offers the storage grant, and opens either the log
    folder or the whole private tree.
  * **Claude Code picks a provider from Settings.** The sign-in step lists the
    providers this phone already has, derives each one's address for Claude
    Code (its trailing `/v1` or `/v1beta` stripped, because Claude Code
    appends `/v1/messages` itself), and writes the chosen provider's key and a
    picked model into the agent's own settings in one call. A provider saved as
    OpenAI on a new-api / one-api gateway serves `/v1/messages` on the same
    host, so it is offered too — the whole point of reusing the provider is not
    to configure it twice. A provider whose key the app cannot read is shown,
    not hidden: the row is disabled with the reason, and a hand-typed gateway
    stays one tap away.

## 0.3.12+16 — 2026-11-10

Picking a provider for Claude Code wrote the gateway into its settings and
then put the sign-in page back, still reading the answer from before the
write. The person was left one step short of the conversation they had just
set the agent up for.

  * **The sign-in state is read again after the settings file changes.** A
    status read already running when the provider was saved was started
    against the old file, so a new read no longer shares its answer; the
    sign-in page asks the agent again instead of trusting the held result.
  * **A saved provider goes on to the new conversation.** When the gateway
    is what signs the agent in, using it now closes the sheet the same way a
    finished sign-in does, instead of stopping on the sign-in page. Editing
    the gateway of an agent that was already signed in still stays on the
    page.

Reading a provider's models and testing it were the last two things this app
did with the person's key, from its own HTTPS client, as itself. Some gateways
answer anything that is not a known coding client with a 200 and a sentence
saying only OpenCode, Codex or Claude Code may use them — a "successful" read
that lists nothing, and a test that passes against a refusal.

  * **The server makes the request now, not the phone.** The provider entry is
    written to `opencode.json` and reloaded once, then the app asks the server
    to read the endpoint's own model list: a small script runs inside the
    server's own environment, reads the address, key and custom headers out of
    the config it just wrote, and asks with the identity OpenCode uses
    (`opencode/<version>`). The key never comes back to Dart, and the app opens
    no connection to a provider.
  * **The key is written into the config**, as the person asked, so the server
    can use it. The config, its temporary sibling and every backup are created
    `0600` under `umask 077`; the key is still never logged, shown or echoed.
  * **Testing is a real turn.** The old five hand-made requests (reply, stream,
    tool call, system prompt, finish reason) are gone: the server opens a
    session pinned to the provider and model, sends one short message, waits
    for the agent loop to go idle, reads the reply, and deletes the session.
    Nothing is left in the person's history.
  * **No silent fallback.** If the in-app server is not answering, the provider
    is not loaded, or the script cannot run, the form says so and stops. It
    never retries from the phone.
  * **Saving is now part of both actions**, because the server can only read
    models and send messages with what its config holds. A provider with no
    models is a valid config, so the entry is written first and the ticked
    models after the list arrives.
  * **A failed read is retried three times**, one second, two, then four, and
    only for failures that can change by themselves — a dropped connection, a
    timeout, a 502, a server still starting. A refused key or a wrong path
    answers at once. When every attempt fails the last list stays on screen
    with a line saying so.
  * **The certificate trust sheet no longer covers these reads**: the server
    does its own verification. What remains on this phone is the balance
    lookup, which is a read of the person's own account.

## 0.3.11+15 — 2026-11-09

AI Team could not start on a phone whose own server was OpenCode 2.1.1.

  * **The engine and the app disagreed about the server version.** The phone
    engine still accepted only 2.0.29, while the app installs and runs 2.1.1.
    The protected restart therefore ended with `unsupported_server_version`
    and the setup page said the team could not begin work, even though the
    engine itself was answering.
  * **The engine now accepts the two server versions it has been tested
    against**, 2.0.29 for phones that have not taken the update and 2.1.1 for
    current installs. It still validates the live `/openapi.json` contract
    before any session or prompt request, and reports the version the server
    actually runs instead of a fixed one.
  * **A 2.1.1 driver schema is now part of the engine tests**, captured from
    the real server, so a future server update that drops an operation fails
    the build rather than the team.

## 0.3.10+14 — 2026-11-09

ColorOS and some other Chinese ROMs still replaced the keyboard with their
own "secure keyboard" in the provider form. The password input type was not
the only trigger.

  * **A field that turns suggestions off is a password to Android.**
    Flutter's engine adds `TYPE_TEXT_VARIATION_VISIBLE_PASSWORD` whenever
    `enableSuggestions` is false, even with `obscureText: false`. A URL is
    no escape: `TYPE_TEXT_VARIATION_URI` (0x10) is a subset of
    `VISIBLE_PASSWORD` (0x90), so the URI bit is swallowed. ColorOS treats
    every password variation as credential input and takes the keyboard
    over. Every KitField keeps suggestions on now; autocorrect and IME
    learning stay off, and the key field still draws its own dots.
  * **The terminal and the typed-name confirmation join the same rule.**
    xterm keeps suggestions on with learning off, and the confirmation no
    longer hides its suggestions, so neither reaches Android as a
    password.

## 0.3.9+13 — 2026-11-07

One sentence was wrong. The sign-in page told agents that take a key that
"sign-in isn't ready on this phone yet", which reads like a missing feature
rather than a different kind of setup. It now says what is true: the agent
reads its key from its own settings on this phone, and the terminal is where
that setup happens.

## 0.3.8+12 — 2026-11-07

Claude Code could only be used with a Claude account.

  * **A gateway is now a first-class way to use Claude Code.** Code that
    talks to an Anthropic-compatible endpoint (a company gateway, a
    self-hosted proxy, a regional reseller) had no way in: the agent's
    sign-in step offered only `claude auth login`, so a person without a
    Claude account could install the agent and never start a conversation.
    The step now offers "Use a third-party endpoint": a base URL, a key and
    an optional model, written into Claude Code's own settings file
    (`$CLAUDE_CONFIG_DIR/settings.json`, the `env` block it documents) and
    nowhere else.
  * **The saved key is never read back.** The form shows whether one is
    saved, not what it is; changing only the address or the model keeps it,
    and the settings writer refuses a write that would leave the endpoint
    without a key. The key travels to the phone base64-encoded in one
    app-authored program, so no quote, newline or space in it can change the
    command, and a symlinked settings file is refused rather than followed.
  * **A gateway counts as signed in, without a 60-second detour.**
    `auth status` only knows about Claude accounts and called a configured
    gateway "signed out" — after a minute of waiting. The check now reads the
    settings file first and answers at once; the account command runs only
    when no gateway is configured.
  * **Removing the endpoint is the way back.** The settings file keeps every
    other key (permissions, other env values); removing the endpoint drops
    only the four keys this app wrote, and an account sign-out is no longer
    offered while a gateway is in use.

## 0.3.7+11 — 2026-11-07

Two dead ends, both in the keyboard-to-endpoint path.

  * **A certificate the device cannot chain no longer stops the model
    list.** The read failed with "the certificate of this address could not
    be verified" and offered nothing to do about it — a self-signed gateway,
    an incomplete chain, or a proxy that signs with its own CA all land
    there. The transport now keeps the certificate the endpoint actually
    presented, names the reason (self-signed, unknown issuer, expired, wrong
    host), and the form shows its SHA-256 fingerprint with one explicit
    action: trust that certificate for that origin and retry. Nothing is
    accepted silently, an expired certificate is never offered, and a
    different certificate is refused again — including when a previously
    trusted one changed, which is reported as a change rather than a
    first-time question.
  * **The same trust covers the other two provider reads.** The three
    connection checks and the balance lookup used their own clients with no
    trust and, for the checks, no proxy setting; they now share the model
    list's client. Trusts are stored per profile with the rest of the local
    provider preferences, and Advanced shows the fingerprint with a way to
    revoke it.
  * **A provider save's config reload now uses the server's own trust.**
    It built a bare `HttpClient`, so a remote server whose certificate the
    person had already verified failed the reload and was told to restart
    for nothing.
  * **The key field no longer asks for a secure keyboard.** Its keyboard
    type was `visiblePassword`, which Android classifies as a password field
    even though it shows what is typed — the exact signal Chinese ROMs use
    to swap in their secure keyboard. The dots were already drawn by the
    controller; the field is now plain text with suggestions off.

Verified against a real HTTPS server with a self-signed certificate: the
read is refused with the certificate attached, the same read with its
fingerprint returns the models, a wrong fingerprint is refused, and the
probe and balance clients reach the same server only with the trust.

Builds are `0.3.7+11`.

## 0.3.6+10 — 2026-11-07

Providers is the app's own window now. The server's provider list is hidden:
an entry written into `opencode.json` was merged onto a catalogue the running
process had already built, so a key, an address or a model switch saved there
could not change what the server served — and the page showed a list that
promised exactly that.

  * **Every "Providers" door opens the provider window** — settings, this
    phone, usage, chat notices, the model picker and deep links. The server's
    own list is not read at all in that mode, so no row can offer a fix it
    cannot make.
  * **A save changes this phone's picker as well.** The ticks are written
    twice: into the config entry (what the server reads) and into the local
    model library (what the picker reads). A server that never re-reads its
    config can no longer put back a model the person turned off.
  * **"Models and checks" keeps a door** at the bottom of the provider
    window, so the all-providers switchboard and the per-model tests stay one
    tap away.

Builds are `0.3.6+10`.

## 0.3.5+9 — 2026-11-07

Three answers to "I changed a provider and nothing happened":

  * **The server now receives the provider file at start-up as well as on
    disk.** `OPENCODE_CONFIG_CONTENT` has the highest precedence of any
    config source, so the entries the app writes still apply if the server's
    own path resolution looks somewhere else after an update. The start
    script reads `opencode.json` (up to 64 KiB) and exports it before
    `exec`; nothing else about the file changed.
  * **Only the path OpenCode 2 actually reads is written.** The store used
    to prefer whichever config existed, so a server upgraded from OpenCode 1
    kept every save in `.config/opencode` — a directory the running server
    never reads. It now always writes `.oc-opencode2/config/opencode`;
    `XDG_CONFIG_HOME` is pinned there by the start script.
  * **The provider list is split by where a provider comes from.** Built-in
    templates and custom channels are separate sections, each with a line
    saying how saving differs: a built-in entry is merged onto the server's
    catalogue (so unticked models are written as off), a custom one is the
    whole catalogue. Previously both were mixed into "configured" and
    "available", which hid exactly that difference.

The agents section also gains an **Agent tools** row: it counts the optional
tools this phone can install and already has, using the same engine the
"Add tools" sheet runs, and opens that sheet.

Builds are `0.3.5+9`.

## 0.3.4+8 — 2026-11-06

Cutting a provider down to a few models now works. A config entry's `models`
map is merged onto the catalogue the server already has, so leaving a model
out never removed it: tick three of ninety, save, and all ninety stayed. That
is not a form bug — the entry was correct and the server had no instruction
to drop the rest.

  * **Unticked models are written as off.** OpenCode 2 entries get
    `models.<id>.disabled: true`; an OpenCode 1 (v1) entry gets a
    provider-level `blacklist`, because its model schema rejects unknown keys
    and a `disabled` field there would invalidate the whole file.
  * **The whole known catalogue is covered**, not only what the form happened
    to list: the server's current models for that provider are merged in, so
    an entry saved before this rule existed loses its extra models on the next
    save instead of keeping them forever.
  * **Reading the config back keeps the split.** A `disabled` entry is shown
    unticked, never as a model the person picked, and saving writes it back
    off instead of quietly turning it on again.
  * **The catalogue is reloaded after a save**, so the picker shows the new
    list at once rather than the pre-save snapshot until it goes stale.

Checked against the real `@opencode/cli` 2.1.1 binary: a provider with 79
catalogue models, 2 ticked, reloaded to exactly those 2 through `/api/model`.

Builds are `0.3.4+8`.

## 0.3.3+7 — 2026-11-05

Fetching a model list is rebuilt around the ways it actually failed on real
gateways, so "I typed the address and the key and got nothing" has an answer
in every case:

  * **More than one spelling is tried.** A bare host asks `/models` first
    (NewAPI and OneAPI answer there), then `/v1/models`; Gemini adds
    `/v1beta/models?pageSize=100`. A 404 at one path moves to the next
    instead of ending the read.
  * **More than one auth scheme is tried.** Bearer first, then `x-api-key`
    with `anthropic-version`, then `x-goog-api-key`, then no key at all. A
    401 moves to the next scheme; a 404 does not.
  * **The key is cleaned before it is sent.** A paste that wraps a key over
    two lines used to make `HttpClient` reject the request as a format error
    and report "the base URL is not a valid address". Every kind of
    whitespace is removed instead.
  * **Custom headers that the platform cannot send are dropped, not fatal.**
    A Chinese `X-Title` or a newline in a value used to break the model list,
    the probes and the balance query alike; the config still keeps the header
    verbatim, because the server may accept more than the phone can.
  * **The failure names the cause and shows the requests.** Timeout, TLS,
    DNS, 401, 404, a web page served with 200 (a login wall or a firewall),
    an empty list — each has its own sentence in the app's language, and the
    attempted URLs with their status codes are listed under it.
  * **A successful read says where it read.** The models tab shows the URL
    and the count. If the list answered on a deeper root than the one typed
    (`https://gw.example.com` → `/v1/models`), the base URL is changed to that
    root and the form says so — otherwise the saved provider would list
    models and 404 on every message.
  * **The models tab reads on arrival** when the address and a key are
    already there, and the configuration tab has its own "fetch" action, so
    the list is reachable without discovering the tab first.

The connection probe now asks for a tool call with `tool_choice: required`
rather than `auto`: a model that answers in prose instead of calling the tool
was failing the check for a reason that has nothing to do with the endpoint.
Verified end to end against a live NewAPI-style gateway: two models listed,
all three probes green.

Builds are `0.3.3+7`.

## 0.3.2+6 — 2026-11-05

Three more providers ship, taken from their own integration docs rather than
from rikkahub's list:

  * **魔搭 ModelScope** — `https://api-inference.modelscope.cn/v1`, OpenAI
    compatible, access token as the key. Its `/v1/models` answers without a
    key, so the models tab fills itself.
  * **AgentRouter** — `https://agentrouter.org/v1`. One entry covers both
    halves of what its docs describe: OpenAI-compatible models stay on the
    default protocol, and switching the protocol to Anthropic keeps `/v1`, so
    the request lands on `/v1/messages` — which is where the Anthropic SDK
    puts it when the docs say "base URL without `/v1`".
  * **书生·端砚 (Intern TokenPlan)** — `https://discovery-api.intern-ai.org.cn/v1`,
    Responses protocol. It is stateless: no `previous_response_id`, and
    reasoning effort cannot be set per request.

All three are ordinary rows of the same list: nothing is written until one is
filled in, and every field stays editable. Builds are `0.3.2+6`.

## 0.3.1+5 — 2026-11-04

Providers are one list now, and it is the app's own. The app ships the same
twenty entries rikkahub opens with — OpenAI, Gemini, AiHubMix, APIMart,
SiliconFlow, DeepSeek, Moonshot, OpenRouter, Vercel AI Gateway, DashScope,
Volcengine, Zhipu, StepFun, 302.AI, Hunyuan, xAI, Suixiang, MaruCode, MiniMax
and MIMO — and they sit in the same window as the ones you add: configured
entries first, the rest under "available", each opening the same three tabs.
Nothing is written until you fill one in. A shipped entry keeps its id (so
`openai` stays `openai`), takes the address it ships with as "restore
default", and can be pointed anywhere.

The server's own provider rows are gone from Integrations: they could take a
key and nothing else — no address, no protocol, no models. That window now
lists only what the server actually reports as connected, plus the way into
the provider list. An entry under a shipped id that the form cannot read
(a hand-written override, say) is shown as a signpost instead of a blank row,
so saving can never replace it by accident. Builds are `0.3.1+5`.

## 0.3.0+4 — 2026-11-04

Providers are now a first-class section, arranged the way the person thinks
about them. The list opens with a template picker — OpenAI, Anthropic, Gemini,
DeepSeek, Moonshot, 智谱, OpenRouter, 硅基流动 or a blank one — and a provider's
page has three tabs: configuration, models and advanced. Configuration holds
the enable switch (local to this phone), name, API key, base URL with
reset-to-default, the wire protocol (Chat Completions, Responses, Anthropic
Messages or Google Gemini) and a read-only request path, plus an optional
balance endpoint with a JSON path. Models asks the provider for its own list
with exactly the address, key and protocol above — saved or not — and ticks
what to enable, with search, select-all-filtered and a manual id. Advanced
holds extra headers with the usual presets and the three connection checks,
now testable per model. Gemini is a real protocol now: model list, probes and
config entry. Custom headers are written into the config and sent by the app's
own requests. The key field is masked again, with an eye to show it and Paste
beside it: the dots are drawn by the field's own text rather than by a password
flag, so no Android skin swaps in its secure keyboard. Builds are `0.3.0+4`.

## 0.2.0+3 — 2026-11-04

Providers are now managed, not just added. Integrations lists the custom
providers written into the server's config, opens one in the same form filled
in (key included, id locked), tests it with the key it already has, and removes
it with a backup left on disk. An existing entry can change protocol without
retyping anything. Model catalogs gained a switch per model: a gateway serving
hundreds of models shows only the ones this phone keeps, and turning one off
never touches the server or another client. The provider check is three
requests now — plain reply, streaming, tool call — opens pre-filled and runs at
once from the list. Tool rows gained a long-press menu that writes one tool's
persistent enable/disable on the server. Builds are `0.2.0+3`.

## 0.1.1+2 — 2026-11-03

Token usage now sits under the composer (input, output and cache reads for the
last turn), every provider's model catalogue can be browsed from Integrations,
and any model can be checked with five small requests: plain reply, streaming,
tool call, instruction following and the max-token finish reason. Conversations
can be deleted from the list (long-press) where the server allows it. A fork now
shows where it came from, can open its origin, and can be started from a single
prompt. Switching a conversation to another provider warns about images, tool
results and context size before the request, and a provider parameter refusal
offers to switch back instead of resending. Builds are now named from
`pubspec.yaml`, so this release is `0.1.1+2` and its artifacts carry that
version.

## 2.1.0+57 — 2026-10-31

Two home-screen widgets (Conversations and Status), Git inside the
conversation, an Inbox for everything that waits on you, one Stop that is
always in the same place, a new Appearance with five styles (Solid, Soft,
Brutal, Paper and the new Signal) and optional Glass, Simplified Chinese for
about 92 % of the app (thanks @Azx8788, #107), the phone's server on OpenCode
2.1.1 and keeping itself up to date, and many fixes for replies that stalled,
failed or showed the wrong state. After you update, everyone starts on the
Solid style with the moving background off. Full notes:
[docs/releases/v2.1.0+57.md](docs/releases/v2.1.0+57.md); pictures:
[docs/releases/v2.1.0+57/README.md](docs/releases/v2.1.0+57/README.md).

## 2.0.0+56 — 2026-10-19

Scheduled prompts that run with the app closed, dev servers you can watch,
preview and stop, a manager for the Linux inside the app (what is running,
ports, storage, and a safe Reset Linux), a first-time setup that finishes in
one go, Kilo and Cline beside Claude Code, Codex, Gemini and OpenCode, a
Conversations widget in five sizes that asks and answers on the home screen,
a terminal that copies to the clipboard and opens links, and nothing painted
red. OpenCode 1 support has ended; OpenCode 2, direct Codex and Paseo remain.
Full notes: [docs/releases/v2.0.0+56.md](docs/releases/v2.0.0+56.md).

## 1.4.0+54 — 2026-10-15

Home-screen widgets that act on your agents (Allow, Stop, Steer, voice),
Continue with… to hand a conversation to another agent, a live background in
20 looks, app-only text size, a one-line chat header, steering instead of a
queue, and AI Team on OpenCode 2 with new phones starting on OpenCode 2, as
we prepare to end support for OpenCode 1. Full notes: [docs/releases/v1.4.0+54.md](docs/releases/v1.4.0+54.md).

## 1.3.0+53 — 2026-10-10

Claude Code chats get Files, Changes, Terminal, Worktrees, Fast mode and
Import from Claude Code; waiting questions are answered from the Conversations
list; Delete and Archive conversation are back; AI Team can pause, delete and
force-stop from the phone; more languages and plain-word errors. Full notes:
[docs/releases/v1.3.0+53.md](docs/releases/v1.3.0+53.md); pictures:
[docs/releases/v1.3.0+53/README.md](docs/releases/v1.3.0+53/README.md).

## 1.2.0+52 — 2026-10-07

Claude Code on the phone beside OpenCode, every connection on the phone in
one conversation list, Claude's sub-agents as conversations of their own,
and the first Shorebird (over-the-air) release since 1.0.17. Full notes:
[docs/releases/v1.2.0+52.md](docs/releases/v1.2.0+52.md).

## Unreleased — Paseo backend (2026-09-19)

Built and verified locally on `feat/paseo-backend-20260919`; not merged.

- **Claude Code and Pi from the app, through a Paseo daemon** (experimental).
  A third connection type next to OpenCode and Codex: the open-source Paseo
  daemon runs beside the agent CLIs on the computer and the app drives it
  over one WebSocket. Sessions, streamed text and tool calls, permission
  cards (including "always allow" as the runtime's own suggested rule),
  permission modes, models per runtime and usage work; files, git, terminal
  and attachments are off for this backend. Plain `ws://` is accepted only on
  this device and on Tailscale addresses, and the daemon's public relay is
  never used. See `docs/paseo-connection.md`.

## 1.0.42+43 — Local checkpoint (2026-09-11, later)

Built and verified locally; no CI, no public download.

### AI Team · Gas City — Sprint B: decisions, controls, merge

- **A small front on the host** (`tool/host/cp_front/front.py`, Python
  stdlib) sits on the computer's Tailscale address in front of the
  supervisor. It identifies each phone by its Tailscale login, allows
  writes only for the logins you list, gives every mutation an idempotent
  receipt, passes event streams through, and adds merge readiness, merge
  request approval, a boundary-checked merge and a policy document. The
  app finds it on port 8373 and prefers it over a bare supervisor.
- **Answer decisions from Activity**: choices, approvals and free-text
  prompts send to exactly the requesting interaction; the row shows
  "Sent · waiting for the host to confirm", becomes "Answered" only when
  the host confirms, and never re-sends on its own ("Sent, unconfirmed —
  check on the host before re-sending" with a manual Retry). Destructive
  confirmations are two-step and red. Failed runs offer Retry, restart or
  reassign, View logs and Cancel work.
- **Notifications** for a decision requested, a run failed, a run ready for
  review and a run completed, with fixed copy and ids only, deep-linking to
  the exact gate.
- **Agent controls**: Message, Nudge, Pause/Resume, Stop and Restart
  (two-step), Reassign work; **run controls**: Cancel run / Close batch;
  **Start a run** sends an objective with a supervision level to the
  planner (Mayor) and shows "Planning… (Mayor)" until a run appears.
- **Merge from the phone**: readiness checklist, one-confirmation Approve
  request, and a two-step Merge that names the missing line or the host
  boundary that blocks it. Force-merge, reset and worktree deletion do not
  exist on the phone.
- **Supervision policy** and boundaries from the host shown read-only on
  the run overview and in the start sheet.
- Host guides for Ubuntu (verified), Fedora/Arch, macOS and Windows (WSL)
  with a performance disclaimer per kind of computer, chosen when you add
  the host. Controls exist only when the host front grants them; a plain
  supervisor stays read-only.

### Evidence

- `docs/qa/ai-team/write-proof-2026-09-11.md`: live writes through the
  front against Gas City 1.4.1 on the PC — sling with idempotent replay,
  nudge round trip (host refused: agent busy), stop, close batch, merge
  readiness — with receipts and stream events.
- Full suite: 3590 tests, 0 failed (table in `docs/qa/ai-team/README.md`).
- On-device: Android 15's seccomp rule found and worked around (Android
  builds of gc/bd/dolt running natively in Termux, agent in proot); polecat
  proven end to end on the emulator; on the phone the polecat starts in 7 s
  and works while Termux is on screen, but Android kills the tree once
  Termux goes to the background — mitigation documented for Sprint C.

## 1.0.41+42 — Local checkpoint (2026-09-11)

Built and verified locally; no CI, no public download.

### AI Team · Gas City (optional plugin, read-only first slice)

- **New optional plugin**, off by default and enabled per saved server:
  More › Plugins › AI Team. Add a Gas City supervisor by address and city,
  or accept the discovery card the app shows once when the connected
  computer runs one. Turning it off removes every cached value and secret
  for that server; deleting the server sweeps them too.
- **Workspace card**: one number, one sentence, one action. Agents
  working, progress bar with done / working / blocked segments, the runs
  that matter, and "Showing data from HH:MM · host unreachable" when stale.
- **AI Team home**: Runs (active → waiting/blocked → completed), Agents
  (fleet with state words and glyphs), Needs you (decisions, failed runs,
  review-ready, blocked agents). Host chip opens technical details with
  provider, version, city and the side-by-side terms ("Work · bead",
  "Run · convoy", "Agent · polecat").
- **Run detail**: Overview answers the five questions top to bottom;
  Work tab as a grouped list (graph view on wide screens with a
  dependency DAG, critical path and blocked chain); Agents tab scoped to
  the run; Timeline with filters and jump-to-latest.
- **Agent detail**: identity, runtime, current work, a step log parsed
  from the agent's transcript, and a live output page (mono, LTR,
  Follow). Output stays on the phone after the host forgets the session.
- **Activity**: AI Team items join the list in priority order; the gate
  sheet renders choices, confirmations, free-text prompts, gate beads and
  classified run failures, read-only for now ("Answer this on the host").
- **Usage**: "Team today · $0.42 est. · 12.4k tokens" on the run overview
  and agent runtime; always labelled estimated, absent without data.
- Every screen is localised (English and Arabic, ~350 new strings), laid
  out at 320 dp and 2.5× text, LTR and RTL.

### Plumbing

- `OrchestrationGateway` domain interfaces and product models with total
  state enums (`unknown` never crashes a list); Gas City DTOs and mappers
  that round-trip every recorded response; a Python fixture server with
  `normal`, `blocked`, `failed` and `stream-drop` scenarios; the read
  adapter with a host probe, problem+json handling and an SSE client that
  resumes with `Last-Event-ID`. Plain `http://` is accepted only to
  loopback and tailnet addresses (100.64.0.0/10, `*.ts.net`).
- Plugin-off regression: with the plugin off, Workspace, Activity and
  Settings contain no plugin widgets and the OpenCode gateway sees exactly
  the same calls as before.
- Real read proof against Gas City 1.4.1 on the PC, on loopback and over
  the tailnet: counts match `curl`, stream resume has no duplicates.

### Evidence

`docs/qa/ai-team/README.md` indexes the two spike reports (PC and phone),
the recordings, the read proof and the suite results. Headline from the
phone spike: Android 15's seccomp policy kills Go 1.26 programs that call
`faccessat2`; Gas City, beads and Dolt rebuilt for `GOOS=android` run
natively in Termux, with only the OpenCode agent inside proot.

## 1.0.40+41 — Local checkpoint (2026-09-10, later)

Built and verified locally on the same day as 1.0.39; no CI, no public
download.

### Delegation and approvals

- **Approvals per session** (Session menu › Session actions › Approvals):
  keep *Ask each time*, or let this phone answer each permission request
  with "Allow once" while it is connected. Subagent sessions can inherit the
  setting, and can override it. Nothing is ever saved as "always allow";
  the server's own deny rules still apply; a failed automatic answer leaves
  the request visible.
- Background subagents were proven end to end against a real OpenCode 2
  server and a live model: the parent gets one result card, it survives a
  cold restart, and the child stays out of the main session list.

### Reliability found during that proof

- Connecting to an OpenCode 2 host from a profile saved as OpenCode 1 no
  longer fails with a cast error; the app redetects the generation.
- A provider rejecting the model's credentials no longer shows an empty red
  banner; the banner names the problem and where to fix it.
- Choosing a model without a variant no longer reports "This choice is no
  longer available" after it was applied.
- A tool the server ran is never labelled "Not run".

### Handoff and launch surfaces

- **Continue on computer**: copy the exact terminal command that resumes
  this session in its project folder (OpenCode 1 or 2), with a pointer to
  session export for moving between servers.
- **Continue on phone**: show a QR with an `opencode-mobile://session` link
  that opens the same session on another phone holding the same saved
  server; unknown servers get an honest "not saved on this phone" state.
- **Pinned-session shortcuts**: long-press the app icon for up to four
  pinned sessions (titles only), plus Connect and New task.
- **Quick Settings tile**: shows how many requests need you and opens
  Activity; reads a cached count so it works while the app is closed.

## 1.0.39+40 — Local checkpoint (2026-09-10)

Arabic and right-to-left support, plus the daily-use fixes batch. Built and
verified locally; no CI run and no public download yet.

### Language

- Choose **System, English or Arabic** in Settings › Appearance. The choice
  is saved on the device, applies immediately without leaving the current
  screen, and survives restart. A failed save keeps the previous language
  and offers a retry.
- Every app-authored label, hint, error, sheet and empty state is translated.
  Code, file paths, URLs, commands, model and provider names and everything
  the server sends stay in their original form and direction.
- Narrow phones at 2.5x text keep every control reachable in both layout
  directions; long captions wrap instead of pushing buttons off the edge.

### Chat and workspace

- Background subagent results arrive as clear result cards with a link to
  the child session instead of raw wrapper text.
- The session menu groups the everyday views (Results, Find, Timeline,
  Changes, Todos, Subagents) as chips and folds display toggles and session
  actions into two expandable groups.
- While a run is active, the delivery hint or the Steer/Queue toggle appears
  only once you start typing. OpenCode 1 says plainly that steering mid-run
  needs OpenCode 2.
- Workspace and Activity show one inventory notice instead of repeating
  "loaded / incomplete" in three places, and say when a count is partial.

### Files and review

- Files remembers source-first ordering and your code wrap choice per saved
  server; the same choice follows code into snapshots, previews and diffs.
- Review controls stay reachable at compact sizes with large text.

### Appearance

- The theme picker previews real text, code, buttons and surfaces before you
  apply; browsing never changes the live theme, and Apply is explicit.

## 1.0.37+38 — Unreleased

Changes since **1.0.34+35** (2026-09-06), whose source is tagged
[`v1.0.34+35`](https://github.com/Eslamasabry/opencode-mobile-next/tree/v1.0.34%2B35)
at `b618d30`. This section describes the development candidate, including the
quota batch and subsequent integration work. Downloads are not yet available:
the combined verification and fresh Android installation checks are in progress.

### Reading and working from a phone

- Keep streamed Markdown readable while you scroll away from new messages.
  Horizontal code/table gestures do not change whether the conversation follows
  new content. Use **Jump to latest** when you are ready to catch up.
- Wrap code, open a full-screen snapshot with stable selection, or copy its
  original fenced body. Copy failures have a retry. Tables grow to fit their
  content, including large text and inline-code headings; code starts at the
  beginning of the line in both left-to-right and right-to-left layouts.
- Read CSV and TSV as literal tables or original source, view a bounded static
  SVG locally, and turn PDF pages on Android 10 or newer. Copy and Save retain
  original content; partial, unsupported and malformed files have explicit
  fallbacks. PDF rendering runs in a separate isolated process.
- Add a **Context capsule** from Chat Add: collect labeled notes, errors, code
  and selected screenshots, review them, then append to the existing draft.
  Cancel preserves that draft, and applying never sends it.
- Put permission, question and form blockers together under **Needs you** in
  Workspace, with each session shown once. Keep Search directly accessible and
  move occasional section actions into a labeled menu.
- Add Android **Connect** and **New task** launcher shortcuts. New task opens a
  blank conversation on the current server and preserves other saved drafts.

### Results, return visits and development services

- Add **Run results** to Activity digests: inspect server-recorded outcomes,
  command exit codes when supplied, and file evidence from completed tools.
  Incomplete history and missing outcomes remain explicit; an idle session does
  not become a success claim. Open the recorded output or original conversation.
- Show a compact Workspace return brief for unreviewed sessions and outstanding
  decisions. Review results, answer, or continue directly. Dismissal is saved for
  the exact displayed work and does not mark conversations read or resolve requests.
- Start a blank task in a fresh Git worktree on supported OpenCode 1 servers.
  Show preparation, failure and unconfirmed states, allow an explicit open-anyway
  choice, and leave created worktrees intact when the user stops waiting.
- Add **Manage project → Development services**. Save a command and visit URL
  without executing it; supported OpenCode 2 servers can start a managed service,
  inspect bounded output, and stop or restart the exact service the app created.
  Lost responses are reconciled before another start. Other servers retain the
  save/copy/visit actions.
- Keep queued prompts whose delivery was not confirmed for review instead of
  automatically sending them again after reconnect or restart. Review, edit,
  explicitly resend, or discard; a failed local write keeps the recoverable draft.
- Opt into check-in reminders for sessions seen busy at checks spanning the
  chosen interval. Activity shows due check-ins separately from pending
  decisions. Private notifications make at most one dispatch attempt per
  observed interval; sampled observations do not claim uninterrupted work.

### External agents and private connections

- Open **External agents** from Servers for the supported A2A 1.0 JSON-RPC
  text-task journey. Inspect an agent card, explicitly send a reviewed task,
  answer requested input, inspect bounded results, reopen saved tasks or request
  cancellation. Full unsent drafts survive Back and restart; uncertain sends
  require review and are never automatically resent.
- Connect through the official Android **Tailscale** app with install/open/return
  guidance, a reviewed HTTPS address and the existing server authentication and
  connection test. Typed fields survive the handoff. App presence is reported
  separately from VPN or server connectivity; no tailnet is configured for you.
- Open **Codex account** from a connected supported host's server menu. Start
  device-code sign-in explicitly, cancel the attempt owned by this view, and
  refresh account status and independently reported usage/rate windows. The
  host keeps credentials; missing data stays unavailable. Initial support is
  limited to the verified Codex CLI 0.153.4 protocol.

### Backlog follow-through

- Inspect installed plugins from Library on supported OpenCode 2 servers.
  Read status and safe package/source details; changing location or reconnecting
  clears old-source results and refreshes the inventory.
- View MiniMax general subscription-pool percentages through an explicitly
  configured collector. The app requests fresh consent for the selected provider;
  missing, unsupported or unverified allowances never become a zero balance.
- Check the app-managed Termux server's observed process state and version from
  Servers, with direct access to setup controls and no automatic restart.
- Copy a reviewed, safely quoted OpenCode 1 attach command for a reachable HTTPS
  server. The command contains no password and is revalidated before copying.
  Unsupported connections retain the metadata reference.
- Run the offline demo through production chat, streaming, edit permissions and
  diff review with its own in-memory gateway and stores. Reset and exit dispose
  the simulation while preserving saved servers and unsent work.

### On-device setup and session recovery

- Show setup progress immediately, including while Termux is still responding.
  Use a flat page with readable, colored output that fills the available height.
- Inspect the managed Ubuntu installation before choosing a path. A fresh install
  offers OpenCode 1 (**1.18.29**, the default) or OpenCode 2 beta
  (**0.0.0-beta-18600**). Existing installations retain their runtime choice across
  repair, stop and restart; the app does not silently migrate them.
- Guide the first Termux connection with copy/open, paste and keyboard-Enter
  illustrations. Verify automatically after returning from Termux, with explicit
  permission, error and retry states.
- Keep the installation elapsed time tied to the accepted operation, including
  backgrounding and reopening the setup screen. Reduce optional Ubuntu package
  installation while retaining Git, SSH, certificates and the pinned runtime.
- Require the compatible Ubuntu binary package explicitly during npm setup,
  retain version pinning and temporary-cache cleanup, and expose install output.
- Keep prior sessions and global search accessible when the project list is empty.
  This session fix also appeared in the focused 1.0.35+36 CI APK.
- Tidy **Workspace** so sessions are the subject: an empty Unreviewed work
  brief collapses to one quiet status line, the project-recovery notice is one
  short dismissible sentence, rows no longer repeat the open project's folder,
  **Manage** sits on the project row instead of a session-like row below, the
  server-wide search is labelled **All sessions**, and the composer pill is
  replaced by explicit **New session** and **Isolated task** actions.
- Redesign **All sessions**: conversations are grouped into one card per
  working directory, newest folder first and newest session first inside it.
  Folder chips narrow the list, a summary line counts sessions and folders,
  rows use relative times and the shared title rule, and folders that share a
  name are told apart by their parent.
- Never work in the server's home folder. Workspace now asks you to **Create a
  new folder** (managed Termux server) or **Open a project folder** by its path
  before a session can start; the home folder and the filesystem root are
  refused everywhere a location is chosen or restored, and a previously saved
  home-folder location is forgotten with a notice. The managed server starts in
  `/root/projects` instead of `/root`. Earlier conversations from the home
  folder stay reachable through **Search all sessions**.

### Saved prompts and attachment recovery

- Update the compatible file-picker and Riverpod dependencies, preserve the
  integrated file-rendering packages, and refresh exact dependency notices.

- Move new stash attachment payloads from preferences into a separate,
  app-private file vault. Ordinary draft cleanup no longer shares ownership of
  stash payloads. The existing stash feature and 50-entry limit are retained.
- Migrate older inline attachments when **Saved prompts** opens. Failed writes
  leave the original saved content intact and expose a retry; no silent eviction
  or truncation is used to make migration fit.
- Search saved prompt text, attachment filenames, review references and locations
  without loading attachment payloads.
- Restore attachments asynchronously, identify missing/corrupt/temporary files,
  and ask before restoring only the available content. Canceling or changing the
  profile, project or conversation cannot replace the wrong composer.
- Save the current prompt before replacing it. Remove a fully restored source
  only after the destination draft is saved; retain source copies for partial
  recovery and structured review references.
- Include stash files in profile deletion, retain cleanup ownership after
  failures, and allow retry without losing track of orphaned payloads. Bound
  attachment reads while streaming, not just with a pre-read file-size check.

### Provider accounts and sign-in — supported OpenCode 2 servers

- Add **Manage accounts** for individual saved credentials: inspect labels,
  request activation, rename, or confirm removal without disconnecting every
  account. Environment-backed connections remain server-managed.
- Show **Active** only after a confirming server event. Initial loads and stream
  gaps show unknown active state; an accepted switch request alone does not
  establish which account is active.
- Add command-method sign-in with explicit confirmation before the selected
  server executes its declared authentication method. Check or cancel the
  existing attempt; the app does not execute a shell command on the phone.
- Retain bounded OAuth/command recovery metadata across navigation and app
  restarts. Resume, check, enter a code, cancel, and forget locally are explicit
  actions tied to the original profile, server origin and project/workspace.
- Keep browser authorization URLs, one-time codes, submitted answers and provider
  tokens out of recovery preferences. Disclose failed recovery writes; never
  automatically restart an uncertain sign-in. An attempt ID lost before the
  start response arrives cannot be recovered through the current contract.
- Route authorization links through the shared external-link policy. Credential
  changes and authentication recovery use fresh, scope-checked operations;
  uncertain outcomes remain actionable rather than being reported as success.

### MCP management — supported OpenCode 2 servers

- Add confirmed removal of an MCP server from the current **runtime location**.
  Recheck the inventory before dispatch and prevent duplicate removal requests.
- Refresh server and resource lists after removal, including uncertain network
  outcomes. Keep existing content available when refresh fails.
- Distinguish runtime removal from persistent configuration: a configured server
  may return after restart. Unsupported servers do not advertise the action.

### Remaining quota and consumption

- Add **Settings → Remaining usage** for Codex account windows, with reported
  percentages, reset times, freshness, unknown values and stale/error states.
  This requires an explicitly trusted, separately deployed collector and an
  authenticated same-origin proxy; installing the app alone does not enable it.
- Require consent on each screen visit and an explicit read. Cancel old reads on
  profile deletion, source changes and disposal. No quota background polling,
  quota notifications or persisted snapshots are added.
- The optional collector uses a selected Codex OAuth source, never refreshes or
  writes credentials, and does not forward provider tokens to the phone. Its
  internal upstream endpoint can change; no live-account validation or collector
  deployment is claimed by this implementation.
- Keep Claude subscription collection **unavailable** pending a supported,
  permitted integration. The experimental path introduced during development is
  disabled before credential or network access. Retired Claude settings warn
  without preventing a valid Codex collector from starting.
- Group existing **Usage and cost** records by provider. Add provider/model/
  variant filters, matching-record subtotals and clear filters while retaining
  the selected report's date/project totals. Variant records do not inflate
  distinct model counts; consumption is never converted into subscription quota.

### Android voice

- Add **Read reply prose** with explicit speech-engine consent, a picker of
  installed voices marked offline, and a visible **Stop reading aloud** control.
  Read only the loaded reply prose; omit code blocks and tool details, and
  reject oversized input instead of silently truncating it.
- Add a foreground **Voice conversation** loop using existing local dictation:
  listen, review/edit, insert, explicitly Send, and optionally read a reply.
- Add an optional, temporary **Speak replies** switch. After consent and explicit
  Send, compatible OpenCode 1 connections can read the completed reply to that
  exact dispatched message. Unsupported or ambiguous reply ownership stays
  manual. Stop, Exit, backgrounding and scope changes retire pending speech.
  The microphone never opens automatically, and tool approvals remain visual.
- Pause for pending decisions, active turns or a disconnected transport. Stop
  playback before microphone capture, and invalidate stale audio/transcript
  results on interruption, backgrounding or source changes.
- Voice-conversation drafts are temporary: unsent text is discarded on leaving
  the mode, chat or app, rather than autosaved or placed in the offline retry
  queue. Ordinary typed-draft behavior is unchanged.
- Speech is handled by the separately installed system engine. An offline voice
  flag is not a network-isolation guarantee; that engine's privacy practices
  apply. No speech engine or voice is installed automatically.

### Onboarding, attention and navigation

- Add **Try demo** to first-run Servers: a simulated prompt, reply, review and
  approval journey that can be reset or exited without accessing a real server,
  provider, profile or file.
- Add **Guide → Connection help** to explain pasted address rules locally.
  Include private HTTPS/reverse-proxy and device-side tunnel guidance, explain
  why another computer's localhost is not this phone, and keep remote HTTP
  blocked even on LAN/tailnet ranges. This is not a connectivity or VPN test.
- Add **Server attention** from Servers using available local data. Inactive
  profiles and unavailable counts stay unknown; this is not concurrent live
  monitoring across every saved server.
- Add on-demand **Completion digests** in Activity from cached server metadata,
  with conversation/review actions. Idle does not establish success, and no AI
  summary or additional model request is made.
- Add reviewed **web-source text** to the composer: public URLs and optional
  user-pasted excerpts. No page is fetched and no prompt is sent automatically.
  This is URL review, not an implemented web-search adapter.
- Improve global/related-session navigation and add confirmed **Copy handoff**
  with reviewed attach commands where supported and session/project metadata
  references as the fallback. Neither includes sign-in secrets or executes
  a command automatically.

### Desktop, iOS preparation and fixes

- Add keyboard-focusable desktop context menus with **Shift+F10/Menu**, visible
  focus, corrected popup placement, and protection against duplicate or stale
  actions. Surface file-drop failures with safe recovery guidance and prevent
  overlapping drop handlers.
- Fix About tab layout at large text sizes and use platform-accurate secure-
  storage guidance instead of promising Linux libsecret on every platform.
- Ignore saved Android background-service opt-ins on unsupported platforms
  without making native calls or changing the saved preference.
- Add an experimental **iOS 15+ remote-client source target**, branded icons,
  Keychain configuration and unsigned simulator CI. It does not enable Termux,
  Android background services, local voice, camera or QR scanning on iOS.
  This is preparation—not a released or device-verified iPhone app.
- Update the managed Termux OpenCode pin from **1.18.25 to 1.18.29**. New managed
  installs use it; existing installations update through the Termux update flow.
  Remote computer-hosted servers remain independently managed.

### Upgrade and delivery notes

- Stash storage now has a separate **256 MiB** vault budget, with up to **five
  attachments / 32 MiB of encoded payloads per stash**. Oversized legacy entries
  remain unmigrated and recoverable. Older app versions do not understand the
  new file-reference format; downgrade compatibility is not guaranteed.
- Local sign-in recovery is limited to **16 records / 512 KiB per profile**, with
  a recovery window of at most **24 hours**. Expiry or local forgetting does not
  cancel a remote process or revoke provider credentials. Profile deletion
  removes local recovery data only.
- Older app versions do not understand the queued-send dispatch marker and can
  retry an unconfirmed entry. Review those entries before downgrading.
- Intended Android CI downloads are **test-signed**, not production-signed.
  Updating an existing installation requires a compatible signing certificate;
  do not uninstall an existing app with unsaved local data just to force an
  incompatible build to install.
- Native code and bundled assets changed, so this is **not a Dart-only Shorebird
  patch**. Linux/Windows builds remain experimental; iOS native/plugin/privacy
  and device validation remain outstanding. Artifact availability and final
  verification results will be recorded separately when completed.

## 1.0.34+35 - 2026-09-06

Changes since **1.0.33+34** (2026-09-02), including the interim `dev-06447b6`
preview and subsequent work. [Full comparison](https://github.com/Eslamasabry/opencode-mobile-next/compare/v1.0.33%2B34...v1.0.34%2B35).

### Composer, photos, and draft recovery

- Rework the composer with a full-width editor, quieter action row, larger
  touch targets, and stable keyboard focus and selection. Add reply actions,
  image thumbnails, and Clear draft text with Undo.
- Save draft text and attachments per server and conversation. Attachment-only
  drafts use app-private file storage; review partially missing attachments
  before restoring the available content.
- Show Copy and Retry when saving fails. Back and New chat wait for saving;
  leaving unsaved work requires a choice. Full storage does not silently evict
  older drafts.
- Add Android Camera and Photo library actions with recovery tied to the
  original server, conversation, and location. Copy photos into private
  storage and validate image type and size before attaching them.
- Add Older drafts review for ambiguous legacy text: search, read, copy,
  append, or explicitly delete. Appending preserves the source and current
  draft; legacy attachments remain with the source.
- Add a persistent prompt stash with up to 50 entries per server, location
  review on restore, searchable reuse, and the last 50 sent text prompts.
  Keyboard history navigation preserves the unfinished draft.
- Retain queued prompts after storage failures and block stale sends after
  location changes, discard, or removal of the source server profile.

### Finding, organizing, and moving conversations

- Pin conversations locally per server and reopen them from a pinned section.
- Search the transcript, tool text, and filenames with highlighted excerpts
  and match navigation. Search older history on demand; add Ctrl+F, F3,
  and Escape keyboard controls.
- Load newest messages first, preserve the reading position while loading
  older pages, and paginate scoped and all-project conversation lists.
- Track unread completions, mark conversations read while actively viewing
  them, and offer a private local-only read-history option.
- Add complete OpenCode 2 JSON export, redacted by default, with an explicit
  unredacted option and recoverable save failures.
- Add reviewed OpenCode 2 JSON import with a visible destination, validation,
  conflict handling, and reconciliation after uncertain server responses.

### Agent controls and visibility

- Keep model and reasoning choices specific to each conversation. Synchronize
  OpenCode 2 server-owned model and agent selections; retain explicit choices
  in offline snapshots.
- Add per-server model favorites and recents, a searchable picker with
  All/Favorites/Recent tabs, clear filters, and F2 / Shift+F2 cycling.
- Add Running work for related agents and supported OpenCode 2 commands:
  paged output, Copy/Follow, timeouts, confirmed Stop, and reconnect recovery.
- Expose Background for supported running work, including Ctrl+B; honor
  differences between OpenCode 1 and OpenCode 2 capabilities.
- Add an OpenCode 2 Note for the agent editor with conflict review and saved
  transcript feedback, without exposing note contents in status notices.
- Allow reviewed OpenCode 2 session skill activation, with Run agent now
  and protection against duplicate or stale activation.
- Add an OpenCode 2 Active context inspector with search, type filters,
  selectable text, and Copy. It shows server-reported active messages after
  compaction, not the exact provider request or exact token accounting.
- Add Usage and cost totals by date range and all/current-project scope,
  including token, model, and tool summaries where supported by the server.

### Workspace, review, and connection reliability

- Preserve selected files, patches, and viewed state during review refreshes.
  Add explicit staged revert review while protecting unfinished prompts.
- Navigate up folders with Back, search files while typing, refresh sessions
  from Workspace, and show the active execution directory.
- Improve file-preview controls and copy the full loaded text. Resume terminal
  output with correct UTF-8 byte offsets, including Arabic and emoji.
- Keep permission and question replies tied to their original request and
  location; retire resolved sheets and prevent duplicate replies.
- Start a chat from a command, retain arguments and destination on failure,
  and retry without unnecessarily creating another conversation.
- Keep cached content visible during refresh errors with Retry. Ignore stale
  connection probes, catalog loads, and pagination responses.
- Preserve provider/OAuth destinations across location changes. Explain that
  OpenCode 2 MCP additions are runtime-only and prevent accidental replacement.
- Make managed local-server restart respect ownership and active work.
- Replace oversized More tiles with grouped rows, add tools/settings search,
  and improve small-screen and large-text layouts.

### Packaging and maintenance

- Establish a permanent public Android signing identity; show app version,
  package ID, and certificate in About. CI previews use a separate stable signer.
- Require device authentication for notification-based tool approval on
  Android 12 and newer.
- Use `opencode-mobile` for Linux package, launcher, and runtime paths, with
  ownership checks to protect the OpenCode server CLI. Keep Linux and Android
  release checksum manifests separate.
- Update the generated SDK to upstream `f12e14cf`, including
  `ProviderConfig.options.chunkTimeout: false` support.
- Fix unnecessary native photo-recovery calls at startup and bundle accurate
  notices for all 13 added photo/file-picker dependencies.
- Refresh setup, troubleshooting, compatibility, privacy, and support docs;
  add public security-reporting guidance and repository metadata.

### Upgrade notes and known limits

- **Signing transition:** `1.0.33+34` and CI-signed `dev-*` APKs cannot update
  in place to this public signer. Preserve local drafts, queued prompts, and
  connection details before removing an older installation; uninstalling erases
  local app data. See release notes for certificate fingerprints.
- Android remains the primary platform. Desktop builds are experimental;
  English is the supported UI language. This is not a full-parity or stable v1 release.
- OpenCode 2 features depend on the pinned beta contract. Unsupported server
  capabilities remain unavailable; active context is a server snapshot.
- Physical-device camera, process-death recovery, and install/upgrade smoke
  testing remain incomplete. Photos support PNG/JPEG/GIF/WebP, not HEIC or video.

## 1.0.33+34 - 2026-09-02

- Added provider presentation and live Android background status.
- Added OpenCode 1 and OpenCode 2 beta support, QR pairing, activity inbox,
  phone-sized diff review, local voice transcription, and Termux hosting.
- Published the first public-alpha Android APK.

The original Linux assets for this version were withdrawn because their
installer could collide with the OpenCode server command. The Android APK is
still available from the release page.
