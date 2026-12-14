# Contributing

Thanks for helping out. Bug reports, ideas and pull requests are all welcome.

## Reporting a problem

Open an issue and include:
- which mod, and the game version;
- what you did, what you expected, and what happened;
- the lines about the mod from `%APPDATA%\Godot\app_userdata\HOOD\mods_log.txt`.

For a security problem, follow [SECURITY.md](SECURITY.md) instead of opening a public issue.

## Changing a mod

1. Read [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
2. Make your change, and add or update tests in `tests/`.
3. Bump the mod's `version` and add a `CHANGELOG.md` entry.
4. Run the checks and tests. Both must pass:

   ```
   python tools/check_mods.py
   python -m unittest discover -s tests
   ```

5. Open a pull request that describes the change and how you tested it in game.

## Ground rules

- Only original work. Never commit files, scripts or art taken from the game (`HOOD.pck`), or anything you don't have the right to share.
- Keep each mod self-contained, and keep its `kind` honest: anything that changes gameplay is `gameplay`.
- By contributing, you agree your work is released under the [MIT License](LICENSE).
