# The files of the Linux machine

What the emulated machine of an iPhone starts with. Agents run their commands in it; see `Sandbox/`.

| File | What it is |
|---|---|
| `kernel` | Linux for riscv64, its image packed with gzip |
| `initrd` | The program that prepares the disk and runs the commands |

They are made by `tool/iphone_linux/`, which also says where the source of each comes from. The source of Linux
is unchanged. Without them the app has no Linux and says so.

Linux is under the GNU General Public License, version 2. Its text and the place of its source are in
`assets/licenses/iphone-linux.txt`, which the app shows under *Licenses*.
