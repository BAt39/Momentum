# Beta security review

Scope: SwiftUI client, Python HTTP and SQLite backend, Telegram polling,
media uploads/transcription/exports, and a clean source release.

## Changes and checks

- Loopback binding plus Host, Origin and cross-site checks. Sensitive API routes
  require a high-entropy private local key; mutations also require the CSRF token.
  Media access uses path-scoped HMAC capabilities (native) or authenticated session.
- Private data directory and key permissions. New attachments created exclusively
  with 0600 permissions. Existing personal data remains in place.
- HTTP upload metadata cannot specify an arbitrary existing path. Centralized
  stored-file name validation and path containment reject escapes and symlinks.
- FFmpeg/ffprobe restrict local input protocols and permitted demuxers; untrusted
  manifest/playlist formats are not allowed. Internally generated concat lists
  are explicitly permitted. External decoders are still security-sensitive.
- SQL uses SQLite parameter bindings, including dynamically updated columns
  selected through a fixed allowlist. Regression includes SQL-shaped text.
- Limited concurrent HTTP requests, read timeouts and route-specific body caps.
- No inherited Telegram credential in the transcription subprocess environment.
- No personal database, tokens, local footage/music, model weights, user content
  or working history in the source distribution. Original brand assets only;
  documentation screenshots use demonstration data.
- X sign-in disabled in the source beta.

## Verification

Run the offline regression suite and local security tests before each release.
The findings above are not a guarantee of absence of vulnerabilities. Review
third-party dependencies and repeat the checks when updating native or server code.
No external security script or scanner was downloaded or executed.

Text-only audit references:

- [OpenAI Security Best Practices](https://github.com/openai/skills/blob/main/skills/.curated/security-best-practices/SKILL.md)
- [OpenAI Threat Modeling](https://github.com/openai/skills/blob/main/skills/.curated/security-threat-model/SKILL.md)
- [OWASP Secure Agent Playbook security guidance](https://github.com/OWASP/secure-agent-playbook/blob/main/plugins/code-security-skills/skills/security-guidance/SKILL.md)
