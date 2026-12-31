# Security

Report a problem in private, through
[a security advisory](https://github.com/colatte/crema/security/advisories/new),
not in an issue. Only the latest version gets fixes.

What matters most here:

- **The keys.** Crema listens for the media keys and nothing else. Anything that
  makes it see what you type, or lets another app act through the permission
  it holds.
- **The updates.** An update that installs without a valid signature, a forged
  feed that Crema accepts, or anything that reaches the signing keys.
- **The helper process.** Crema starts a Perl script that ships inside the app to
  read what's playing. Anything that makes it run other code, or that uses what
  a player reports to do so.
- **Data leaving the Mac.** The update check is the only thing that should.

Some limits are already known and written down, with the reason each one stands,
in [docs/KNOWN-GAPS.md](docs/KNOWN-GAPS.md): an older signed feed served again,
forged readings on BetterDisplay's channel, and files swapped inside `Crema.app`
by something that can already write to it. A way to do more with one of them is
worth a report.

Say the Crema version, the macOS version, the Mac, and the steps.
