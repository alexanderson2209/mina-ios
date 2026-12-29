---
name: share-check
description: Checks that nothing private or belonging to the game leaves this Mac, then commits, pushes, packs or publishes. Use it before every git commit, push, release, zip, pull request or upload of this project, before making the repository public, when the user says "commit", "push it", "share it", "release it" or "send this to someone", and when checking whether a file may be shared.
---

# Check before sharing

`CLAUDE.md` says what may be shared. In short: our own scripts, docs, shims and the zip may; the game, anything made from it, secrets and personal details may not. An upload can't be taken back, and git keeps what was deleted, so the check comes before the commit, not after.

Share only when the user asked for that upload. A request to commit isn't one to push, and a push isn't permission for a new release.

## Steps

1. **Look at what would go out:** `git status --short` and `git diff`. Read the new text. Leave files alone that you didn't expect.
2. **Pack, if the zip is going out or shims, converter or patches changed:** `scripts/pack.sh`. It fails unless the zip makes the same app as the converter.
3. **Run the check,** with the zip if there is one:
   ```sh
   python3 -I .claude/skills/share-check/scripts/share_check.py ~/Library/Caches/mina-ios/mina-ipa.zip
   ```
   It searches the files, all of git's history and the zip for the user's IDs, home folder, keys and tokens, for forbidden kinds of files, and for files of the game. It names the place, never the value. Look at each finding. Don't silence one by loosening the check unless you're sure that it's harmless.
4. **Check by eye what a search can't find:**
   - pictures: artwork of the game, or a screenshot with something personal
   - names, account names or places in the text
   - code of the game in notes. Only the instruction snippets of the patch list are allowed
   - new code from elsewhere: is its license allowed, and are the license text and the credit included? Nothing from PortMaster's GPL parts or mina-recomp
5. **Commit** with a message that says what works now. End it with the attribution line from your instructions. The author has to be the user's private GitHub address.
6. **Before a push,** check where it goes: `git remote -v` and `gh repo view --json visibility,url`.
7. **Say what went out and where:** commit, number of files, private or public.

## If something is found

- **Not committed yet:** take it out and run the check again.
- **Committed but not pushed:** tell the user. Taking it out of the last commit rewrites it, so ask first.
- **Already pushed:** stop and tell the user at once. A password, token or key has to be replaced, not only deleted. Don't rewrite pushed history on your own.

A finding in the user's own words, such as a name they want to publish, is their decision.

## Private or public

The repository was still private on 2026-12-28, and its page wasn't live. Don't trust this line: step 6 shows what is true now. Once it's public, everyone sees every push at once, with all of git's history, and pushes to `docs/` change the page at https://alexanderson2209.github.io/mina-ios/ too. So the check comes before each push, not only before a release. The user decided to publish the pictures of the game in `docs/images/` and `docs/web/`. That covers those pictures; ask before adding others.

`PRIVATE_WORDS="word one,word two"` in `.env` adds words to search for, such as an account name or an email address. `.env` itself is never shared.
