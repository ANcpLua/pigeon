# Working on Pigeon

Start with the [README](README.md). The checkout is public: use invented mail, names and keys, and keep Alexander's on
the Mac.

- `./build.sh` builds and checks, `./install.sh` installs. CI runs `./build.sh` for each push
  and `pigeon window-selftest`, which takes the keyboard and does not run on Alexander's Mac.
- `pigeon preview DIRECTORY` draws the window on invented agents, dark and light, without the keyboard.
- `Package.swift` pins Vitals to a commit. To take over a change from there, set the new commit and run `./build.sh`.
- Never two links to the relay at once, and never a program held that can have the keyboard.
- The protocol's other end is [agents-relay](https://github.com/ANcpLua/agents-relay), `schema/link-v2.json`. A new
  frame goes to a peer only after that peer has named it.
- Work goes to `main` once `./build.sh` passes. Short commit subjects, no emoji.
