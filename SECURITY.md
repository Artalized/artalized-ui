# Security Policy

This repository follows the security policy of the Artalized platform:
[`Artalized/artalized`, SECURITY.md](https://github.com/Artalized/artalized/blob/master/SECURITY.md).

## Reporting a vulnerability

Report it privately, with the "Report a vulnerability" button on the Security tab of this repository.
If you cannot use GitHub, email `security@artalized.com`. Please do not open a public issue.

## Sign in only to servers you trust

- **Google sign-in** hands the server a token from Google that proves who you are. The server needs it
  to check your account. Google makes that token for the Artalized client and not for one server, so
  until it expires, about an hour later, a dishonest server could use it to sign in as you to another
  Artalized server that admits your account.
- **Open in editor** starts the program that the project names in `.artalized/config.json`. The client
  shows that name, and asks first when it is anything other than the plain name of an installed
  program.
