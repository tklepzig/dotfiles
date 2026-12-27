# tmux tips

Useful things tmux can do out of the box. Our own key bindings are in the
[cheatsheet](../cheatsheet/keybindings.toml).

## Floating panes

Real panes that float above the others. Needs tmux 3.8.

| Key | Does |
|---|---|
| `C-a *` | New floating pane |
| `C-a @` | Float the current pane, or put it back into the layout |
| `C-a g 1` / `2` | Move to the top left / top right corner |
| `C-a g 3` / `4` | Move to the bottom left / bottom right corner |
| `C-a g` + arrow key | Move to the middle of that edge |
| `C-a g` + `Alt` + `1`–`4` or arrow key | Same, and resize to fill that quarter or half |
| `C-a g 0` | Fill the whole window |
| `C-a g ,` | Menu of positions |
| `C-a g .` | Menu of positions and sizes |

| Mouse | Does |
|---|---|
| `Alt` + drag | Move the pane |
| Drag the border | Resize the pane |
| `Ctrl` + drag | Draw a new floating pane |

Move a pane in small steps (`-L`, `-R`, `-U`, `-D`):

```sh
tmux move-pane -R 5
```

Open a command in a floating pane that keeps the focus until it closes:

```sh
tmux new-pane -O htop
```

## Switch sessions quickly

`C-a Shift-Tab` opens a small session switcher. Needs tmux 3.8.

## Relative line numbers in copy mode

Like in vim, so you can see that you need `12k`. Needs tmux 3.7.

```sh
tmux setw -g copy-mode-line-numbers hybrid   # off turns it off again
```

## Type in all panes at once

Sends what you type to every pane of the window. Run it again to turn it off.

```sh
tmux setw synchronize-panes
```

## Browse all settings

`C` in there shows only the changed ones. Needs tmux 3.8 for that.

```sh
tmux customize-mode
```
