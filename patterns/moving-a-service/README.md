# A machine rebuilt, a service moved, by one command

## The problem

"Infrastructure as code" is easy to say and hard to show. A tree of declarations proves nothing until a machine has
been wiped and brought back from it, and a service has been moved to another machine by it, with nobody typing the
steps in between. Every step a person adds from memory is a step the next person will not know to add.

The steps that end up done by hand are rarely the large ones. They are an order nobody wrote down: the data restored
after the service that needs it has started, health asked of a name that has no certificate yet, a unit to stop that
was never on that machine. Each is met once, fixed in a shell, and forgotten, and the claim stays untrue.

So the pattern is one command for a rebuild and one for a move, each printing its plan before it acts, stopping
whole at the first act that fails, leaving the old copy alone until the consumer's own check has passed, and
carrying on from its own journal once the cause is fixed in the code. Every stop is recorded with its fix, and the
claim is made only for the runs nobody touched.

## What runs here

**A machine is code, generated configuration, and data kept elsewhere.** Nothing on a server is its only copy:
the operating system comes from a verified installer and a preseed, the configuration from the declarations, and
each service's data from that service's own backup.

**The rebuild.** One server was emptied of every service, then reinstalled from bare Debian by one command with
nobody at the site: the command fetches and verifies the installer, renders the preseed into it, and tells the boot
loader to start it for the next boot only, so until the disk is partitioned a power cycle returns to the old
system. Six minutes passed from the reboot to the new
system answering. A second command provisioned it: thirty-six minutes to a check called server-ready, which reads
the whole configuration a second time and requires that it changes nothing. That is one machine, once. An earlier
rebuild of another machine failed nine times before it passed; five of those were orders a bare machine exposes,
and four were kinds of defect that each got a build (see What the runs found).

**The move.** A catalogue says which machine runs each service in each environment. The move command changes that
one fact and carries out what follows from it, as numbered acts:

1. *place*: the catalogue, the inventory group, the service's name in DNS and its edge now say the new machine;
2. *state*: the service's data restored on the new machine, from the source its manifest names;
3. *door*: the certificate and the front door there;
4. *deploy*: the service installed and started by its own deploy;
5. *check*: the consumer's own checks against the service's name;
6. *stop-old*: the old copy stopped and disabled, only now;
7. *tidy*: what the old machine no longer needs.

With `--plan` it prints the acts and their undo and runs none. Without, it writes a journal as it goes. An act that
fails stops the move there, and nothing after it runs, so the old copy is still serving. The cause is fixed in the
code and committed, and `--resume` carries on at that act. An act that restores data is not run a second time
unless the operator says so.

**Four moves, on 2026-12-20, staging copies only.** Two services were each moved to another machine and back. The
drill below reads each run's log.

| Run | Acts | Result |
|---|---|---|
| A secrets service (OpenBao), first leg | 11 | stopped at act 11; closed by a person |
| The same, back again | 11 | whole in 394 seconds, nobody touched it |
| An application with its data, door and deploy, first leg | 24 | stopped at act 9; carried on by `--resume` |
| The same, back again | 24 | whole in 787 seconds, nobody touched it |

The application's consumer checks, health on its name and two scheduled checks of its own, ran inside the move and
passed before the old copy was stopped. A third service, a file store with its databases and object buckets, had
moved in twenty-five acts with nobody touching it two days earlier.

## What the runs found

Each first leg stopped once. Both causes were order, both are fixed in the code, and each second leg ran the fix.

- **A unit that was never there.** The catalogue lists a second port of the secrets service under its own label,
  and the move took the label for a unit to stop. Now a unit that is not on the machine is nothing to stop, so long
  as nothing listens on that port; if something still listens, the act fails.
- **Health asked before the door existed.** The application's restore ended by asking the service's name for
  health. On a machine the application had never run on, the certificate, the door and the deploy come after the
  restore. The restore no longer asks there; the move asks, after the deploy.
- **A journal that held the old text.** The first stop could not be resumed, because the journal kept the failed
  act as it was written before the fix. A person read that nothing listened on the old port and set the journal
  aside. That run is not called clean, and the gap is listed below.

The earlier rebuild found four kinds of defect, each closed by a build: a machine's name written where a role reads
it (a check in CI now refuses one); per-machine variables restating what the catalogue already says (they are
rendered from it); staging data with no declared source (each manifest names it, and a weekly drill restores it);
and router settings set by hand (rendered from the catalogue, with drift reported).

## The configuration, with example values

The one fact a move changes, in the catalogue:

```
- {entrypoint: server, environment: staging, machine: host-b, port: 8200, service: secrets}
```

The commands:

```
rebuild  host-a                              reinstall from the verified installer, fallback timer armed
provision host-a                             every role, then server-ready (the second run changes nothing)
move --plan secrets staging host-b           the numbered acts and each one's undo; nothing runs
move secrets staging host-b --ref TICKET  the acts, journalled; stops whole at the first failure
move --resume secrets staging host-b         from the act that failed, after its cause is committed
move --resume --state-again ...              the same, when the failed act restores data
```

## The drill

[`drill-move.sh`](drill-move.sh) replays a move's act log and refuses every rule a move must keep.

```
./drill-move.sh check runs/secrets-service-second-leg.events   # exit 0: the run broke no rule
./drill-move.sh check runs/secrets-service-first-leg.events    # exit 1: refused, a person finished it
./drill-move.sh selftest                                       # two example runs that pass, eight broken copies
```

The four runs above are in [`runs/`](runs/), one event per line, written from each run's own log. The check
refuses, each on its own line:

1. **order**: data restored after a door or a deploy, or the catalogue changed after either;
2. **door**: the consumer asked before any door or deploy on the new machine;
3. **checked**: the old copy stopped or tidied before the consumer's check passed;
4. **stopped**: an act run after the move stopped, or a stopped move called whole;
5. **resume**: carried on at any act but the one that failed, or a finished act run again;
6. **state**: a failed restore of data run again without being told to;
7. **silent**: the old copy called stopped because its unit is absent, while its port still answers;
8. **hand**: a step a person did. A run with one is not a run nobody touched.

`selftest` runs the check on two example runs, one whole and one resumed, where it must pass, then once on a copy
broken for each of the eight, where that refusal and no other must appear. `ARM=<name>` removes one guard
(`noorder`, `nodoor`, `nochecked`, `nostopped`, `noresume`, `nostate`, `nosilent`, `nohand`), and the selftest
then reports exactly that one case coming out wrong. Exit 0 proved, 1 not, 2 could not run.

## What is still open

- **One rebuild, on one machine.** It has not been repeated on a second machine since the four kinds of defect
  were closed, and a machine with a dead disk still needs someone to start the installer.
- **Clean legs are second legs.** Each service's first move stopped once. A move of a service that has never moved
  should be expected to find one more order nobody wrote down.
- **Production moves were not clean.** The same command moved production services earlier in the same week with
  outages of six to seventeen minutes each and several steps finished by hand. Each of those steps has a fix; five
  of the fixes have no drill of their own yet.
- **A fix to the command's own act cannot be resumed.** The journal keeps the failed act's text, so a stop caused
  by the command itself ends with the journal set aside by a person.
- **The log is written by hand.** The event files were written from each run's output. The move command writing
  them itself is the step that would make the drill a check on every move.
- **One machine holds what the others need.** The machine that carries the shared stores is not covered by this
  claim: its failure stops every service until it is back.
