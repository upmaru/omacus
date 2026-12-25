# Setup

`omacus setup apply` makes the changes of a [plan](setup-plan.md), after the owner has approved exactly that plan. `omacus setup undo` removes what an interrupted setup created. **No [omacus package](packages.md) is published yet, so nobody can use either outside of tests.**

```sh
sudo omacus setup plan --target exos-example-1 --domain example.internal --owner example --json > plan.json
sudo omacus setup apply plan.json
sudo omacus setup undo
```

## Before the first change

Setup stops without changing anything unless all of this is true:

- It runs as root, from the installed package in `/usr/lib/omacus`. No option changes that, so a build in somebody's directory cannot set up the computer it is on. Setup does not install a package.
- It runs no code from the caller. `omacus` starts in `/`, and takes over nothing from the caller's environment but the language. Only the plan's file is found from the current directory. As root, run `omacus` and never `omacusd`, which reads a few variables before it can clear them.
- No other setup is running. See [below](#another-omacus-setup-is-running) if that is not true.
- The plan still holds, and nothing in it is unknown. That includes the build and the version of the package.
- The owner types `apply` and the first 16 characters of the plan's ID in a terminal. An approval counts for this run only and is not stored.
- The plan still holds after the answer.

## Asking Incus

Setup can see only projects that have instances. Before it shows the plan, it asks whether it may ask Incus for the names of all projects. **Asking starts Incus if it is stopped**, and Incus can then also start its networks and instances. Setup works without it, so a no changes nothing.

Only `ask incus`, typed exactly, is a yes. After any other answer setup does not even connect. After a yes:

- It sends one request, `GET /1.0/projects`, to `/var/lib/incus/unix.socket`, and only if root owns the socket and the program behind it. That reads the names and changes nothing in Incus. While Incus starts, setup repeats the request for up to a minute.
- It looks at the computer again, because Incus may have started. If the plan no longer holds, setup ends.
- The plan shows the names, or why there are none. It has another ID than the saved one, because the ID covers the answer. The approval needs the new ID.

`plan` and `review` never ask Incus. The answer is not saved either, so nobody can change it in a file, and it is as old as the question. Projects that appear or vanish later do not end setup, since it leaves them alone.

## Making the changes

Setup makes only what the plan lists, in this order: its record, the account with its group, `/etc/omacus`, the configuration, `/var/lib/omacus`, the unit, the link that starts it with the computer, and last the service. It then waits until the service answers.

- **Nothing changed meanwhile.** Before each step and at the end, setup looks at everything in the plan again, and at everything it has made so far. Any change that is not its own ends it.
- **Nothing is replaced.** Each file, directory and link is made under a temporary name, `.omacus-…`, next to its place. It gets its real name in a way that Linux refuses if the name is taken, even by a link to nowhere.
- **Everything is recorded first.** `/var/lib/omacus-setup.json` lists what setup is about to make, and what identifies it, before it gets its real name. Only root can write the record, and it is on the disk before setup goes on. It stays after setup, as the list of what Omacus owns.

Only once the record says that setup finished does the service make its [installation key](installation-key.md). So there is never a key to undo.

The account's comment names the setup that created it, for the same reason. The system's account tools keep their usual backup copies, such as `/etc/passwd-`.

## If something goes wrong

If a step fails, setup undoes the steps before it, in reverse order. After Ctrl-C, another signal or a kill, the command does the same, because the record is still there. If the command could not do that either, for example because the computer lost power, `omacus setup undo` does.

Something is removed only if it is still exactly what setup created: the same file or directory, with the same owner, mode and content, and nothing else in a directory. The rest stays and is named. The record then stays too, and `omacus setup undo` goes on from there. Two more things can stay:

- **The account**, if `/var/lib/omacus` stays. Linux could give its ID, and so that directory, to another account.
- **Everything**, if systemd cannot stop the service.

Before it removes anything, undo waits for programs that the interrupted run had started, such as `useradd`. They carry a secret that only root can read, and the record has only its hash, so no other program can pass for one. A failed setup undoes only its own record. If it finds one from another setup, it leaves it and says so.

`undo` does not touch a setup that finished. Removing Omacus is not possible yet. Neither is setting up again while anything of an earlier Omacus is there, including kept data in `/var/lib/omacus`.

| Exit code | Meaning |
| --- | --- |
| 0 | `apply`: Omacus is set up. `undo`: everything is gone, or there was nothing to undo |
| 10–14 | As for [`review`](setup-plan.md#approval). Nothing was changed |
| 15 | A step failed, and everything was undone |
| 16 | Something is left. The message names it |
| 17 | Not allowed here: not root, not the installed package, another setup is running, or `undo` of a finished setup. Nothing was changed |
| 129–143 | Ended by a signal, and undone |

### "Another omacus setup is running"

Setup and undo hold a lock, so that two never run at once. The lock is a name in memory and is gone when the program ends, in whatever way. **Any local account can take that name** and so keep both from starting. It cannot change anything that way, or stop a setup that has begun.

If the message stays although no setup is open anywhere, look up who has the name:

```sh
sudo ss --unix --all --processes | grep @omacus-setup
```

End that program, or restart the computer, and try again.

## Tests

| Check | Covers |
| --- | --- |
| `mise run check` | That none of this code can change the computer the tests run on |
| `MIX_ENV=prod mix release`, then `test/apply.sh` | The release on invented hosts. It fails and is killed at every point between two changes, also while undoing, and everything on the computer is compared before and after. Other cases change or take each resource in between, replace system programs with ones that fail, and end setup with Ctrl-C and other signals. An invented Incus writes down every request, to show that a no leaves it alone |
| `test/systemd.sh`, only on a disposable CI runner | The unit under the runner's own systemd: the service's account and rights, what it can see and write, its key, a crash, restart, stop, and undoing a service that runs or cannot start |

`test/apply.sh` runs in private namespaces with their own accounts, files and processes. It uses the system's real account tools, but **a stand-in for systemd**. It needs what [`test/accounts.sh`](status.md#checks) needs.

`test/systemd.sh` changes the computer it runs on, so it refuses to run anywhere else. The runner is Ubuntu. Files on it are made to look like Omarchy with Incus and a router, so it is **no evidence for Omarchy**, where nothing has been tested. It does not restart the computer either.
