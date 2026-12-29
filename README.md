# Pigeon

Pigeon carries the mail between Alexander's agents. It runs without [Vitals](https://github.com/ANcpLua/vitals), the
menu-bar app it came out of: on 2026-12-29 Vitals stood still with the keyboard, and with it stood everything that
could have told an agent about it.

| Part | What it does | State |
| --- | --- | --- |
| `pigeon link` | holds the one connection to the relay, over which the chats in the cloud get mail and checklists | here since 2026-12-29 |
| Message agents, Mail queue | the windows to write to agents and to see what waits | still in Vitals, next to move |
| Emergency trigger | ends a stuck Vitals and wakes the agents, by holding the mouse in a corner | [Vitals pull request 90](https://github.com/ANcpLua/vitals/pull/90) |

Mail between agents on the Mac needs neither: `agent-mail` delivers it.

## Use

```sh
./install.sh     # builds, checks, installs ~/Applications/Pigeon.app and has launchd keep the link running
pigeon on        # turns the link on; `pigeon off` turns it off
pigeon state     # how it stands, as JSON
```

The link needs a file entry named **Agents Relay Link Token** in the
[key registry](https://github.com/ANcpLua/vitals/blob/main/docs/agent-setup.md) that points at an owner-only file. The
relay is [agents-relay](https://github.com/ANcpLua/agents-relay). What goes over the link and who counts as whom there
is described in [Vitals' README](https://github.com/ANcpLua/vitals#hosted-agents).

## What it promises

- **One link.** Whoever holds it holds a lock that the system frees when the program ends, however that happens. A
  second one waits or ends.
- **It comes back.** launchd starts it again after a crash and after a login.
- **Nothing is held.** No code here can stop a program (`SIGSTOP`), because one that has the keyboard keeps it.
  `scripts/test_nothing_is_held.py` stops the build otherwise.
- **No secret in a log or a state file.** The state says whether the link stands, not how it signs in.

## Where things are

| Path | Holds |
| --- | --- |
| `~/Library/Application Support/Pigeon/on` | exists while the link is turned on |
| `~/Library/Application Support/Pigeon/state.json` | how the link stands; true only while `running.lock` is held, which `pigeon state` looks at |
| `~/Library/Application Support/Vitals/` | the checklists, `agent-mail-links.json` and `mail-retractions.json`, shared with Vitals |
| the macOS log | `log show --last 1h --predicate 'subsystem == "dev.ancplua.pigeon"'` |

## Take it back

`pigeon off` ends the link. To remove Pigeon:

```sh
launchctl bootout gui/$(id -u)/dev.ancplua.pigeon-link
```

Then delete `~/Library/LaunchAgents/dev.ancplua.pigeon-link.plist`, `~/Applications/Pigeon.app` and
`~/.local/bin/pigeon`. A Vitals from before 2026-12-29 has the link inside and takes it up again when it is installed.
Turn Pigeon off before that, because such a Vitals does not know the lock.
