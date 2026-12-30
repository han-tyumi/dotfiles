# Setting up Orca on a new machine

The bootstrap installs Orca, its keybindings, its global skills and, for its first
start, the shared settings. These steps stay by hand, in this order:

1. **Start Orca once.** It takes the shared settings on that first start only.
2. **Put the `orca` command on PATH** if `orca status` is not found: **Settings → Orca CLI**.
3. **Install the theme**: `orca plugin install stablyai.orca-catppuccin-theme`.
4. **Check the result**: `nu ~/.config/orca-setup/check.nu` prints what differs from the
   dotfiles, and `Orca matches the dotfiles.` when nothing does.
5. **Sign in**: Orca Cloud with `orca auth login`, and GitHub with `gh auth login`.
6. **Pair** the other machines and your phone, in Orca.
7. **On a Mac, allow computer use** when macOS asks, if agents are to use app windows.
8. **Add the projects** you want there, in Orca or with `orca project setup-clone`.

A machine that runs the factory also needs what the `AGENTS.md` section "The Orca factory"
describes, in this order:

1. The bot, created in Orca under the name `Pallas`, then `chezmoi apply` for its files. Its
   picture and default model are set in Orca.
2. The GitHub App's two files. A repo joins on its first job, which also clones it and sets
   the push guard. One that Orca lists already takes jobs as it is; run
   `nu ~/.config/orca-factory/factory.nu join --repo <owner>/<name>` once for the two labels
   by which intake takes its issues, or when `doctor.nu` says so.
3. The machine's own repo rows in `repos.local.toml`.
4. `nu ~/.config/orca-factory/provision.nu`, then enable the automations it wrote.
5. The app's webhook, if this machine is to receive it. Only one machine can.
6. `nu ~/.config/orca-factory/doctor.nu`, which checks the rest.

## On a machine already in use

`check.nu` only reads. Change what it lists in Orca's own settings, or change
`dot_config/orca-setup/settings.json` when the machine is right and the file is not.
