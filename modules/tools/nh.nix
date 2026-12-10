{
  config,
  lib,
  pkgs,
  inputPackages,
  ...
}: let
  luinPin = inputPackages.luin.luin-pin;
  nhPatched = inputPackages.nh.default.overrideAttrs (old: {
    patches = (old.patches or []) ++ [./nh-iets.patch];
  });
  nh = pkgs.symlinkJoin {
    name = "nh-wrapped";
    paths = [nhPatched];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      wrapProgram $out/bin/nh \
        --set-default NH_FILE ${lib.escapeShellArg "${config.user.homeDirectory}/finix/default.nix"} \
        --set-default NH_ATTRP ${lib.escapeShellArg "nixosConfigurations.${config.networking.hostName}"}
    '';
  };
  ship = pkgs.writeShellApplication {
    name = "ship";
    runtimeInputs = [pkgs.coreutils pkgs.git pkgs.gnugrep pkgs.jq pkgs.nix pkgs.util-linux inputPackages.iets.default nh luinPin];
    text = ''
            die() { echo "ship: $*" >&2; exit 1; }

            repo=""
            input=""
            lint=1
            while [ "$#" -gt 0 ]; do
              case "$1" in
                -h | --help)
                  echo "usage: ship [REPO|FINIX_WORKTREE] [--input NAME] [--no-lint]"
                  exit 0
                  ;;
                --input)
                  [ "$#" -ge 2 ] || die "--input wants an input name"
                  input=$2
                  shift 2
                  ;;
                --no-lint)
                  lint=0
                  shift
                  ;;
                -*)
                  die "unknown option: $1"
                  ;;
                *)
                  [ -z "$repo" ] || die "unexpected argument: $1"
                  repo=$1
                  shift
                  ;;
              esac
            done

            finix=$(realpath -m "''${FINIX_DIR:-$HOME/finix}")
            dev_developing=$(realpath -m "$HOME/dev/developing")
            dev_maintaining=$(realpath -m "$HOME/dev/maintaining")
            remotes=''${SHIP_FINIX_REMOTES:-github forgejo}
            lock=''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/agent/finix-switch.lock
            repo=$(realpath "''${repo:-$PWD}")

            git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || die "$repo is not a git repository"
            dirty=$(git -C "$repo" status --porcelain)
            [ -z "$dirty" ] || { printf 'ship: %s has uncommitted or untracked changes:\n%s\n' "$repo" "$dirty" >&2; exit 1; }
            branch=$(git -C "$repo" symbolic-ref --quiet --short HEAD) || die "$repo has a detached HEAD"
            rev=$(git -C "$repo" rev-parse HEAD)
            subject=$(git -C "$repo" log -1 --format=%s)

            is_personal_repo() {
              [ "$repo" = "$finix" ] && return 0
              case "$repo" in
                "$dev_developing"/* | "$dev_maintaining"/*) return 0 ;;
              esac
              return 1
            }

            repo_lint() {
              local base path
              local -a lint_errors=() diff_range=()
              base=$(
                git -C "$repo" rev-parse --verify --quiet '@{u}' 2>/dev/null \
                  || git -C "$repo" rev-parse --verify --quiet "refs/remotes/origin/$branch" 2>/dev/null \
                  || git -C "$repo" rev-parse --verify --quiet refs/remotes/origin/HEAD 2>/dev/null \
                  || printf '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
              )
              if [ "$base" = "4b825dc642cb6eb9a060e54bf8d69288fbee4904" ]; then
                diff_range=("$base" HEAD)
              else
                diff_range=("$base...HEAD")
              fi
              while IFS= read -r -d "" path; do
                case "$path" in
                  *.orig | *.bak)
                    lint_errors+=("disallowed backup file: $path")
                    ;;
                esac
                case "$path" in
                  */*) ;;
                  *.md)
                    case "$path" in
                      README.md | AGENTS.md | CHANGELOG.md | CONTRIBUTING.md | LICENSE.md) ;;
                      *) lint_errors+=("disallowed root markdown file: $path") ;;
                    esac
                    ;;
                esac
              done < <(git -C "$repo" diff --name-only -z --no-renames --diff-filter=A "''${diff_range[@]}")
              if [ "''${#lint_errors[@]}" -gt 0 ]; then
                printf 'ship: repo-lint failed in %s:\n' "$repo" >&2
                printf '  %s\n' "''${lint_errors[@]}" >&2
                echo "ship: pass --no-lint to bypass" >&2
                exit 1
              fi
            }

            if [ "$lint" -eq 1 ] && is_personal_repo; then
              repo_lint
            fi

            switch_and_push_finix() {
              local finix_rev
              finix_rev=$(git -C "$finix" rev-parse HEAD)
              nh os switch "git+file://$finix?rev=$finix_rev" 9>&-
              for remote in $remotes; do
                git -C "$finix" push "$remote" HEAD 9>&- || die "cannot push $finix to $remote"
              done
            }

            lock_finix() {
              mkdir -p "''${lock%/*}"
              exec 9>"$lock"
              if ! flock -n 9; then
                echo "ship: waiting for another switch ($lock)" >&2
                flock 9
              fi
              git -C "$finix" symbolic-ref --quiet HEAD >/dev/null || die "$finix has a detached HEAD"
              [ -z "$(git -C "$finix" status --porcelain --untracked-files=no)" ] || die "$finix has uncommitted changes"
            }

            common_dir() { git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null; }

            if [ "$repo" = "$finix" ]; then
              [ -z "$input" ] || die "--input is not valid when shipping $finix directly"
              lock_finix
              switch_and_push_finix
              echo "ship: finix $rev"
              exit 0
            fi

            if [ "$(common_dir "$repo")" = "$(common_dir "$finix")" ]; then
              [ -z "$input" ] || die "--input is not valid when shipping a $finix worktree"
              lock_finix
              [ "$(git -C "$finix" symbolic-ref --quiet HEAD)" = refs/heads/main ] || die "$finix is not on main"
              git -C "$finix" merge-base --is-ancestor HEAD "$rev" || die "$branch does not contain $finix HEAD; rebase it first"
              git -C "$finix" merge -q --ff-only "$rev" 9>&- || die "cannot fast-forward $finix to $rev"
              switch_and_push_finix
              echo "ship: finix $rev (landed from $branch)"
              exit 0
            fi

            if git -C "$finix" rev-parse --git-dir >/dev/null 2>&1; then
              [ -z "$(git -C "$finix" status --porcelain --untracked-files=no)" ] || die "$finix has uncommitted changes"
            fi

            if [ -f "$repo/.luin/pins.lock.json" ] && [ -f "$repo/default.nix" ]; then
              sys=$(nix config show system)
              if nix eval -f "$repo" --apply "x: x ? checks && x.checks ? $sys" 2>/dev/null | grep -qx true; then
                echo "ship: nix build checks $repo" >&2
                nix build --no-link -f "$repo" "checks.$sys"
              fi
            elif [ -f "$repo/flake.nix" ]; then
              echo "ship: nix flake check $repo" >&2
              nix flake check --no-write-lock-file "$repo"
            fi

            echo "ship: push $branch $rev" >&2
            git -C "$repo" push origin "HEAD:$branch"

            if [ -z "$input" ]; then
              origin=$(git -C "$repo" remote get-url origin)
              matches=$(luin-pin -C "$finix" match-url "$origin")
              count=$(printf '%s' "$matches" | grep -c . || true)
              [ "$count" -le 1 ] || die "$repo matches several inputs (''${matches//$'
      '/ }); pass --input NAME"
              if [ "$count" -eq 1 ]; then input=$(printf '%s' "$matches" | head -1); fi
            fi

            if [ -z "$input" ]; then
              echo "ship: $repo is in no finix input; pushed $branch ($rev)"
              exit 0
            fi

            lock_finix
            echo "ship: luin-pin update $input" >&2
            luin-pin -C "$finix" update "$input" 9>&-
            if git -C "$finix" diff --quiet -- .luin/pins.lock.json .luin/default.nix; then
              echo "ship: .luin/pins.lock.json already pins $input at $rev" >&2
            else
              git -C "$finix" commit -q -m "bump $input: $subject" -- .luin/pins.lock.json .luin/default.nix 9>&-
            fi
            [ -z "$(git -C "$finix" status --porcelain --untracked-files=no)" ] || die "luin-pin left uncommitted changes in $finix"

            switch_and_push_finix
            echo "ship: $input $rev -> finix $(git -C "$finix" rev-parse --short HEAD)"
    '';
  };
  evaltime = pkgs.writeShellApplication {
    name = "evaltime";
    runtimeInputs = [pkgs.nix];
    text = ''
      HOST="''${1:-${config.networking.hostName}}"
      TIMEFORMAT="%Rs"
      time nix eval \
        ${lib.escapeShellArg "${config.user.homeDirectory}/finix"}#nixosConfigurations."$HOST".config.system.build.toplevel \
        --substituters " " \
        --option eval-cache false \
        --raw --read-only >/dev/null
    '';
  };
in {
  environment = {
    systemPackages = [nh ship evaltime];
    variables = {
      NH_FILE = "${config.user.homeDirectory}/finix/default.nix";
      NH_ATTRP = "nixosConfigurations.${config.networking.hostName}";
    };
  };
  security.wrappers = {
    nh = {
      source = "${nh}/bin/nh";
      owner = config.user.name;
      group = "users";
      setuid = false;
      setgid = true;
      permissions = "u+rx,g+x,o-rwx";
    };
    ship = {
      source = "${ship}/bin/ship";
      owner = config.user.name;
      group = "users";
      setuid = false;
      setgid = true;
      permissions = "u+rx,g+x,o-rwx";
    };
  };
}
