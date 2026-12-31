# Security policy

Momentum is a single-user local Mac application, not an internet-facing server.
Do not expose its port using forwarding, reverse proxies, or public tunnels.
Report suspected vulnerabilities privately to the project's author via the X
profile linked in the README. Do not send tokens, personal records or full
database dumps.

Use current OS, Python and FFmpeg security updates. Never commit your data
directory, API credentials, model files, exported media or private logs.

The initial source beta has not had an independent penetration test or
dependency vulnerability assessment. Authentication separates other local users
and browser origins; it cannot protect against malware already running as the same
macOS user. Local media parsers remain a trust boundary. Telegram content is sent
through Telegram, and local speech models are optional. X OAuth is disabled.
