# Ready

An Issue is Ready when:

- [ ] It says what the user will see or be able to do, in the words of `GLOSSARY.md`.
- [ ] It fits `docs/VISION.md` (and isn't one of the things Radio Menu isn't).
- [ ] It has a type (`type: feature`, `bug`, `chore`, `spike`) and an Area.
- [ ] Its acceptance criteria can be checked by hand on a Mac: which keys, which source, what should happen.
- [ ] A bug says how to make it happen, and what happened instead.
- [ ] It names any outside service it depends on (Spotify Web API scopes, a station feed, Radio Browser) and whether that needs the user to reconnect or change a setting.
- [ ] It's small enough for one pull request.
- [ ] Open questions are answered, and nothing it's blocked by is still open.
