# Contributing to Hacker Client

Thanks for your interest in contributing to Hacker Client!

## License & App Store Distribution Exception

Hacker Client is licensed under the **GNU General Public License v3.0 (GPLv3)** and is also distributed as a paid app on the Apple App Store.

Because Apple's App Store Terms of Service impose distribution terms that may conflict with standard GPLv3 without an explicit permission, by submitting a pull request or other contribution to this repository, you agree that:

1. Your contribution is licensed under the **GNU General Public License v3.0 (GPLv3)**; and
2. Pursuant to **GPLv3 Section 7**, you grant the project maintainer (Andrew Merrin) an additional permission / non-exclusive right to compile, link, sign, and distribute your contribution as part of **Hacker Client** on the **Apple App Store** (and TestFlight) under Apple's App Store Terms of Service, without violating the GPLv3.

If you are not able to grant this permission for a contribution, please do not submit it to this repository.

## Development Notes

- Override `DEVELOPMENT_TEAM` (and bundle identifier if needed) locally in Xcode rather than committing personal signing changes.
- Run `npm test` and Xcode unit tests (`NativeAppTests`) before opening a pull request.
