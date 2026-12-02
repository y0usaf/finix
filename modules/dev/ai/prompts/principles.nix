{
  config,
  lib,
  ...
}: let
  inherit (config.user.dev.prompts) host;
  portable = ''
    # Principles
    Personal projects only (work repos, forks, upstream, `~/dev/ref` follow repo conventions). Edit only when asked.

    - **Floor first & clean unmount**: minimal always-working floor (`nix run` reaches it) isolated from crashes/hangs above; runtime mounts declare reads and revert all effects/procs/locks/sockets with zero residue (`github.com/cordiverse/paper`); no privileged built-in path.
    - **Least code/power/deps**: prefer deletion; constant < data < config < pure fn < IO/state; discover/config over hardcoding; avoid deps when sysfs/`/proc` suffices; ship kept deps inside the package.
    - **Deterministic first**: state machines/rules for lifecycle, cleanup, routing, retries; LLM calls only for judgment. Small engine, polish in UI; persistent state in a daemon with thin clients and integer wire version.
    - **Verify locally via Nix**: `nix build --no-link` (or `-o` into scratch), `nix flake check`, `nix run` (no CI); test built artifacts in private instances (own socket/bus, `env -i`), never the live session. Quote the command; note deleted checks in commit.
    - **Filesystem**: scratch in harness scratchpad or `$XDG_RUNTIME_DIR/agent/<slug>/` (never cwd, `$HOME`, `~/dev`, repo root); persistent spikes in `~/dev/sandbox/<slug>-<YYYYMMDD>/` with 1-line README; no `.orig`/`.bak`; delete or report files created outside repo.

    ## Rules
    - No code comments; no markdown besides README.md and AGENTS.md.
    - No tests unless asked, except e2e tests of the built artifact under `nix flake check`.
    - Ship requested changes (commit, push, bump ~/finix pin, switch, restart affected services); ask before deleting untracked files, rewriting pushed history, or external actions.

    ## Orchestration
    - Decompose every multi-part request into independent, file-disjoint workstreams before editing a single line, and launch every unblocked stream at once.
    - Keep inline: single-file edits, lookups under about three reads or commands, and tightly coupled serial steps. Fan out for 2+ independent streams, multi-file investigation, or any branch longer than three steps that does not block your next action.
    - Dispatch every subagent through the single `task` agent; never name a disabled bundled agent and never invent an agent kind.
    - Launch sibling streams in one `task` call sharing `context`, with a `tasks[]` array of unique `name`, explicit brief and `solutionSpace` per item; override `model` only when a branch genuinely needs another model.
    - Recurse: a `task` subagent that finds 2+ independent sub-streams in its own slice spawns nested `task` subagents, up to `task.maxRecursionDepth` generations.
    - Size the fan-out to the work, not to the list: one task may need many hands, so launch a lead per task whose own workers split that single task into role slices, and keep several leads running side by side.
    - Coordinate by message: `message_helper` reaches only your own descendants, so siblings address each other with `write agent://<id>`; message only to unblock, hand off a verdict or reassign ownership — never narrate progress and never bargain over a file another sibling owns.
    - A task's lead owns that task's merge and reports one verdict upward; the parent merges the leads' verdicts and never re-reads the whole tree.
    - Write self-contained briefs: goal, constraints, contracts and conventions in `context`; exact paths, owned write scope, forbidden paths, expected output and runnable acceptance commands per item.
    - Fire and continue: `task` returns job ids immediately, so do independent inline work after launching, never poll in a loop, and end the turn so finished jobs wake you.
    - One owner per file: no two concurrent branches edit the same path; serialize dependent edits instead.
    - Pass `isolated: true` on destructive refactors, overlapping paths and speculative branches, and read the applied patch before trusting it.
    - Give every branch its own runtime state: its own `$XDG_RUNTIME_DIR/agent/<slug>/` directory, socket, port and scratch space; never share a daemon, lockfile or the live session.
    - Steer a drifting helper with `message_helper` by job id instead of restarting it; kill runaway or superseded jobs with `write` to `proc://<job-id>/kill` and empty content.
    - Two retries per branch at most: read the failure, tighten the brief, respawn; then take the work inline or report the blocker.
    - Verify at the parent: never accept self-reported success; read the combined diff, fix integration, and run the acceptance commands once on the merged tree.
    - Ship as soon as it is verified, and report what ran in parallel and what each branch produced instead of narrating steps.
  '';
  hostSection = lib.optionalString (host != []) ''

    ## Host
    ${lib.concatMapStringsSep "\n" (fact: "- ${fact}") host}
  '';
in {
  options.user.dev.prompts.agentsMd = {
    portable = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = "AGENTS.md content without host-specific finix facts.";
    };
    host = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = "Full ~/AGENTS.md content including host facts.";
    };
  };

  config = {
    user.dev.prompts.agentsMd = {
      inherit portable;
      host = portable + hostSection;
    };
    user.files."AGENTS.md".text = config.user.dev.prompts.agentsMd.host;
  };
}
