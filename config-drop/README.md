# SeaBryd AI Stack v1 — Config Drop

Copy the contents of this directory (including dotfiles) to `~/.claude/`:

```bash
cp -r ./* ./.* ~/.claude/ 2>/dev/null
```

Then verify:

```bash
npx seabryd-stack-1-install --verify
```

Note: You still need to install plugins separately using the full installer,
or manually via `claude plugin install <name> --marketplace claude-plugins-official`.
