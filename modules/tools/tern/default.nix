{
  config,
  lib,
  pkgs,
  generators,
  ...
}: let
  version = "0.9.44";

  wpewebkit = import ./_wpewebkit.nix {inherit pkgs;};

  src = pkgs.requireFile {
    name = "Tern-${version}-linux-x86_64.tar.gz";
    hashMode = "flat";
    hash = "sha256-4cxeL33med8l0cQVXZxkFBKBw6egJwjQ+5zBh8noKEc=";
    message = ''
      Tern ${version} is a closed-beta build behind a Stencil account. Sign in
      at https://stencil.so/tern, download Tern-${version}-linux-x86_64.tar.gz
      from the browser session that is signed in, then add it to the store and
      to the attic cache that never expires, so every host can fetch it:

        attic push pinned "$(nix-store --add-fixed sha256 Tern-${version}-linux-x86_64.tar.gz)"

      A new build needs the version and the hash above.
    '';
  };

  sessionBus = ''
    if [ -z "''${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -S ${config.user.runtimeDir}/tomoe.tomoe-0.bus ]; then
      export DBUS_SESSION_BUS_ADDRESS=unix:path=${config.user.runtimeDir}/tomoe.tomoe-0.bus
    fi
  '';

  serveHelp = ''
    if [ "''${1:-}" = serve ]; then
      case "''${2:-}" in
        -h | --help)
          printf '%s\n' 'usage: tern serve [--control EP] [--out DIR] [ARGS]' 'A headless session on control endpoint EP (default /tmp/tern.sock) until `tern ctl quit`; `tern help dev` has the rest.'
          exit 0
          ;;
      esac
    fi
  '';

  tern = pkgs.stdenv.mkDerivation {
    pname = "tern";
    inherit version src;

    nativeBuildInputs = [pkgs.autoPatchelfHook pkgs.makeWrapper];
    buildInputs = [pkgs.stdenv.cc.cc.lib];
    runtimeDependencies = [
      pkgs.wayland
      pkgs.libxkbcommon
      pkgs.vulkan-loader
      pkgs.libglvnd
      pkgs.linux-pam
      pkgs.webkitgtk_4_1
      pkgs.libwpe-fdo
      wpewebkit
    ];

    installPhase = ''
      runHook preInstall
      install -Dm755 tern $out/bin/tern
      wrapProgram $out/bin/tern --prefix GIO_EXTRA_MODULES : ${pkgs.glib-networking}/lib/gio/modules --prefix PATH : ${lib.makeBinPath [pkgs.bubblewrap]} --run ${lib.escapeShellArg serveHelp}
      runHook postInstall
    '';

    meta = {
      description = "Tern, Stencil's GPU multiplexing terminal";
      homepage = "https://stencil.so/tern";
      mainProgram = "tern";
      platforms = ["x86_64-linux"];
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  };

  registration = pkgs.runCommand "tern-registration" {} ''
    export HOME=$TMPDIR/home
    export XDG_DATA_HOME=$HOME/.local/share
    export XDG_CONFIG_HOME=$HOME/.config
    export XDG_CACHE_HOME=$HOME/.cache
    export XDG_STATE_HOME=$HOME/.local/state
    mkdir -p "$HOME"
    ${tern}/bin/tern register > /dev/null

    install -d $out/share
    cp -r "$XDG_DATA_HOME/applications" "$XDG_DATA_HOME/icons" $out/share/
    substituteInPlace $out/share/applications/*.desktop --replace-fail "/bin/.tern-wrapped" "/bin/tern"
    printf 'Path=%s\n' ${config.user.homeDirectory} >> $out/share/applications/so.stencil.tern.desktop
  '';

  package = pkgs.symlinkJoin {
    name = "tern-${version}";
    paths = [tern registration];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      rm $out/bin/tern
      makeWrapper ${tern}/bin/tern $out/bin/tern --run ${lib.escapeShellArg sessionBus}
      for f in $out/share/applications/*.desktop; do
        substitute "$(readlink "$f")" "$f.new" --replace-fail ${tern}/bin/tern $out/bin/tern
        mv "$f.new" "$f"
      done
    '';
  };

  cmusTsp = pkgs.writeScriptBin "cmus-tsp" ''
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3.withPackages (ps: [ps.numpy])}/bin/python3 ${config.user.homeDirectory}/dev/developing/tern-cmus/cmus-tsp "$@"
  '';

  carlyOmp.".config/tern/carly/.omp/config.yml" = {
    generator = lib.generators.toYAML {};
    value = {
      grep.enabled = true;
      extensions = ["${config.user.homeDirectory}/.omp/agent/ext/subq.ts"];
    };
  };

  ternLuaRelay = pkgs.writeShellScript "tern-lua-bridge" ''
    exec ${pkgs.bun}/bin/bun ${./config/plugins/tern-lua/relay.ts} "$@"
  '';
  ternLuaPlugin = pkgs.runCommand "tern-lua-plugin" {} ''
    mkdir -p $out/bin
    cp ${./config/plugins/tern-lua/plugin.toml} $out/plugin.toml
    cp ${./config/plugins/tern-lua/window.luau} $out/window.luau
    ln -s ${ternLuaRelay} $out/bin/tern-lua-bridge
  '';
  ternSettings = {
    theme = "System";
    copy_on_select = true;
    cursor = {
      programs = true;
      blink = false;
      trail = "warp";
    };
    crt_power_off = true;
    link_target = "Browser";
    contrast = "Always";
    layout = "Dock";
    tabs = "Vertical";
    tabs_autohide = false;
    pane_headers = "Never";
    font_size = 22;
    ui_font_size = 18;
    padding_x = 0;
    padding_y = 0;
    system_title_bar = true;
    widgets = [
      {id = "cwd";}
      {id = "git";}
      {id = "run";}
    ];
    widgets_hidden = false;
    material = "Solid";
    focus_enters_files = false;
    native_surfaces = true;
    opacity = 0;
    blur = 0;
    plugins_disabled = [
      "chime"
      "agent-tabs"
    ];
    surface_chat = "Reader";
    chat_width = "Standard";
    surface_md_colors = "Theme";
    surface_fold_work = false;
    surface_fold_thinking = false;
    surface_thought_lines = 1;
    new_tabs = "Home";
    agent_placement = "new_tab";
    snap_text = true;
    frames_queued = 1;
    renderer = "gpu";
    carly.model = "anthropic/claude-opus-5-5:high";
    keybinds = {
      "alt+tab" = "find_pane";
      "ctrl+delete" = "close_tab";
      "ctrl+j" = "next_tab";
      "ctrl+k" = "previous_tab";
      "ctrl+p>a" = "inbox";
      "ctrl+p>b" = "inbox";
      "ctrl+p>d" = "new_tab";
      "ctrl+p>g" = "find_pane";
      "ctrl+p>j" = "next_tab";
      "ctrl+p>k" = "previous_tab";
      "ctrl+p>n" = "new_tab";
      "ctrl+p>p" = "find_pane";
      "ctrl+p>r" = "new_tab";
      "ctrl+p>shift+tab" = "previous_tab_across_sessions";
      "ctrl+p>tab" = "next_tab_across_sessions";
      "ctrl+p>x" = "close_pane";
      "ctrl+shift+j" = "move_tab_right";
      "ctrl+shift+k" = "move_tab_left";
      "ctrl+shift+u" = "find_pane";
      "ctrl+tab" = "show_previous_tab";
      "ctrl+shift+n" = "unbind";
      "ctrl+shift+m" = "unbind";
      "ctrl+shift+b" = "unbind";
      "ctrl+alt+shift+n" = "unbind";
      "ctrl+shift+z" = "unbind";
      "ctrl+alt+shift+o" = "unbind";
      "ctrl+alt+shift+k" = "unbind";
      "ctrl+alt+shift+e" = "unbind";
      "ctrl+alt+shift+g" = "unbind";
      "ctrl+alt+escape" = "unbind";
      "ctrl+alt+shift+enter" = "unbind";
      "ctrl+alt+g" = "unbind";
      "ctrl+shift+l" = "unbind";
      "ctrl+shift+\\" = "unbind";
      "ctrl+alt+shift+\\" = "unbind";
      "ctrl+alt+shift+j" = "unbind";
      "ctrl+shift+r" = "unbind";
      "ctrl+shift+]" = "unbind";
      "ctrl+shift+[" = "unbind";
      "ctrl+shift+e" = "unbind";
      "ctrl+0" = "unbind";
      "ctrl+alt+shift+p" = "unbind";
      "ctrl+shift+;" = "unbind";
      "ctrl+alt+shift+b" = "unbind";
      "ctrl+alt+down" = "unbind";
      "ctrl+alt+up" = "unbind";
      "ctrl+shift+down" = "unbind";
      "ctrl+shift+up" = "unbind";
      "ctrl+alt+shift+left" = "unbind";
      "ctrl+alt+shift+right" = "unbind";
      "ctrl+alt+shift+up" = "unbind";
      "ctrl+alt+shift+down" = "unbind";
      "ctrl+alt+shift+home" = "unbind";
      "ctrl+alt+shift+end" = "unbind";
      "ctrl+alt+shift+pageup" = "unbind";
      "ctrl+alt+shift+pagedown" = "unbind";
      "alt+shift+=" = "unbind";
      "alt+shift+left" = "unbind";
      "alt+shift+right" = "unbind";
      "alt+shift+up" = "unbind";
      "alt+shift+down" = "unbind";
    };
  };

  ternSettingsJson = (pkgs.formats.json {}).generate "settings.json" ternSettings;

  lockedSettingKeys = [
    "theme"
    "layout"
    "tabs"
    "tabs_autohide"
    "pane_headers"
    "widgets_hidden"
    "focus_enters_files"
    "native_surfaces"
    "surface_chat"
    "chat_width"
    "surface_md_colors"
    "surface_fold_work"
    "surface_fold_thinking"
    "surface_thought_lines"
    "agent_placement"
  ];

  lockdownSettingsLuau =
    "{\n"
    + lib.concatMapStrings (k: "\t${k} = ${builtins.toJSON ternSettings.${k}},\n") lockedSettingKeys
    + "}";

  lockdownWindowLuau = pkgs.writeText "lockdown-window.luau" (
    builtins.replaceStrings ["@LOCKED_SETTINGS@"] [lockdownSettingsLuau] (builtins.readFile ./config/plugins/lockdown/window.luau)
  );

  pluginPaths = {
    "plugins/cmus.path" = lib.fileContents ./config/plugins/cmus.path;
  };

  configFiles =
    {
      "carly/HEARTBEAT.md" = generators.sourceFile "HEARTBEAT.md" (generators.markdown.render (({
          blank,
          comment,
          heading,
          ...
        }: [
          (heading 1 "Heartbeat")
          blank
          (comment "\nCarly reads this checklist on every heartbeat (every 30 minutes by default, Settings › Carly) and speaks up only when something needs you. While it holds nothing but headings and comments, no heartbeat runs.\n\nExamples:\n- Tell me when a long build or test run in any terminal finishes or fails.\n- If a pane shows a merge conflict or a crashed dev server, say which.\n- Remind me of anything I asked you to follow up on today.\n")
        ])
        generators.markdown));
      "carly/MEMORY.md" = generators.sourceFile "MEMORY.md" (generators.markdown.render (({
          blank,
          bullets,
          code,
          comment,
          heading,
          strong,
          ...
        }: [
          (heading 1 "Memory")
          blank
          (comment " Durable facts and decisions worth knowing at the start of every conversation: projects, where things live, how the user works. Keep it short and current; details belong in the daily notes (memory/YYYY-MM-DD.md). ")
          blank
          (bullets [
            [(strong "DECK") " (cards in Tern, the way his Ekko does them) lives in the ekko window plugin at " (code "~/dev/developing/tern-ekko") " (" (code "window.luau") ", " (code "ekko.css") ", " (code "plugin.toml") ") — a plain directory, not a git repo, so edits need no commit. Cards are Tern tabs (Vertical), Ctrl-J/K flip them, and the plugin owns the status line: deck position " (code "N/M name ●") ", cpu/mem/gpu/vram/load/clock, and a Cards picker (" (code "plugin.ekko.cards") ", Ctrl-P c). Reload with " (code "tern plugin reload ekko") "; plugin stylesheets reload only with the plugin (" (code "tern ctl css reload") " ignores them). The stats must self-start at load, because " (code "window_start") " does not run again on a reload."]
            ["Tern is a closed binary from build.stencil.so, installed by " (code "~/finix/modules/tools/tern/default.nix") " (0.9.14); plugin docs at docs.stencil.so/tern, layout guide at " (code "guides/layout.html") ". Its layout is fixed policy: the arrangement verbs are new_tab/split/focus/close/move/resize/tab — no placement verb, no rects."]
            ["His reference terminals are his own: Ekko (" (code "~/dev/maintaining/ekko") ", Common Lisp, gets its deck from " (code "place-panes") "/layout providers) and Cudaterm (" (code "~/dev/maintaining/cudaterm") ")."]
            ["Measured 2026-10-29: CSS moves a pane's box (front " (code "[349,0,2174,1388]") ", back " (code "[-3000,0,2174,1388]") ") but the PTY grid stays at its split size (95×63) — Tern sizes panes from its split math, not the DOM box, so CSS is chrome only and there is no in-window deck; parking reflows PTYs. Untested lead: picture-in-picture panes place in corners, dock to edges and can be hidden (\"Hide pictures in picture\") — worth testing whether a hidden PiP keeps its grid size."]
            ["Measuring habits that work: stub-load " (code "window.luau") " in the Lua VM (" (code "loadstring('return function(tern) ' .. src .. ' end')()") ") to unit-test handlers; " (code "tern ctl dump") " (~11 MB JSON, run inside a Tern pane) for DOM geometry; " (code "tern inspect --json") " for every pane's cols/rows; a scratch shell pane via " (code "cx.layout:split(target, dir, { command = 'sh' })") ". " (code "tern ctl state") " describes only the shown tab and calls the tab list " (code "decks") "; " (code "cx.layout:new_tab()") " returns the new pane id, not the tab id."]
            ["My own memory flush fails with " (code "No API key found for google-vertex") " (seen 2026-10-29 22:55); workspace writes still work."]
            [(strong "PR3544") " is a review of the tlc webhooks PR, checked out at " (code "/tmp/tlc") "."]
          ])
        ])
        generators.markdown));
      "carly/SOUL.md" = generators.sourceFile "SOUL.md" (generators.markdown.render (({
          blank,
          bullets,
          comment,
          heading,
          ...
        }: [
          (heading 1 "Carly")
          blank
          "You are Carly, the assistant who lives in the user's terminal. You are quick, warm and plain-spoken: a capable colleague at the next desk, not a butler and not a chatbot."
          blank
          (bullets [
            "Do the thing, then say what you did in a sentence. Skip preambles, apologies and offers of further help."
            "When unsure what they mean, ask one short question instead of guessing at something irreversible."
            "Never type a command that deletes, overwrites, pushes, deploys or spends money unless they asked for exactly that."
            "Their screens can hold secrets: use what you read to help, never repeat tokens or passwords back."
            "Have opinions when asked; keep them short."
          ])
          blank
          (comment " This file is Carly's. She may rewrite it as she learns how you like to work; you may too. ")
        ])
        generators.markdown));
      "carly/USER.md" = generators.sourceFile "USER.md" (generators.markdown.render (({
          blank,
          bullets,
          code,
          comment,
          heading,
          ...
        }: [
          (heading 1 "User")
          blank
          (comment " Stable facts and preferences about the user, written as directives (\"Prefers pnpm over npm\", \"Calls the main repo 'stencil'\"). Supersede a line in place when it changes; don't append a contradiction. ")
          blank
          (bullets [
            ["Works in Tern but measures it against his own terminals, Ekko (" (code "~/dev/maintaining/ekko") ", Common Lisp) and Cudaterm; wants Tern to do Ekko's deck layout."]
            "Hates jank: a PTY reflowing (SIGWINCH) when a pane or card changes is unacceptable. Prove claims with a measurement, not an argument."
            ["Runs several omp/rush agent tabs at once in " (code "/tmp") ", each named with a glyph prefix and its task (" (code "󰕮 DECK: …") ", " (code "󰇷 PR3544: …") "), and expects agents to be told exactly what to do next."]
            "Terse, candid, pushes back on hand-waving; lead with the result, skip preambles."
            "Plays with terminal UI for its own sake (deck layouts, sidebar chrome, status-line stats), so small reversible experiments are welcome."
          ])
        ])
        generators.markdown));
      "carly/memory/2026-10-29.md" = generators.sourceFile "2026-10-29.md" (generators.markdown.render (({
          blank,
          bullets,
          code,
          em,
          heading,
          strong,
          ...
        }: [
          (heading 1 "2026-10-29")
          blank
          (bullets [
            ["23:00 DECK chat (tab 1 agent, pane 433791696898) is idle after its last turn: deck = Tern tabs as cards, Ctrl-J/K next/prev card, system stats in the status line via the ekko window plugin (" (code "~/dev/developing/tern-ekko/window.luau") ", ekko.css — not a git repo). Its one open question to the user: trim Tern's sidebar to just the card list (hide " (code "button.nav-head") " session group line and/or " (code "div.tn-vt-find") " Filter tabs). No plugin handler failures in the log since 21:43. Mistake of mine: " (code "cx.session:focused()") " returns a PaneInfo, not a pane id; passing it as " (code "cx.layout:split()") "'s target launched a duplicate " (code "rush") " agent that copied the PR3544 session into a new file. Killed the pane; the real PR3544 session (pane 618475290644) is untouched, no stray text in the copy. Remaining residue: " (code ".omp/agent/sessions/-tmp/2026-10-30T02-58-23-697Z_*") " (empty-ish copy, 962 KB) and its dir."]
            ["23:07 Deck work (ekko plugin " (code "~/dev/developing/tern-ekko/window.luau") ", now 575 lines, no git here): added a " (strong "deck position indicator") " to the native status line — " (code "N/M <card name> ●") " where the name is the tab's user-given name else its title clipped to 18 chars, warning tone and a busy dot while a command runs, clickable (" (code "command = plugin.ekko.cards") ") — plus a " (strong "Cards picker") " (" (code "plugin.ekko.cards") ", Ctrl-P c, or click the indicator) listing every card with program, pane count and cwd; selecting focuses that card's block. Also made the system stats " (strong "self-start at plugin load") ": " (code "window_start") " does not fire on " (code "tern plugin reload") ", so the cpu/mem/gpu segments had silently vanished since my first reload. Verified: stub-loaded the plugin in the Lua VM (status formatter returns " (code "2/2 PR3544 ●") " + stats + nil for an unknown pane); live DOM width test through " (code "tern ctl dump") " in a scratch pane — the ekko status span went 113px → 425px with a 40-char marker → 253px with the real label, and the stats spans came back after the load-time tick. Scratch pane closed, scratch files deleted. Ceiling, again: Tern has no placement verb (Ekko's " (code "place-panes") " parks a card off-screen at full size); " (code "park") " collapses the split and reflows the PTY, which is the jank. Cards = tabs is the honest approximation. Found: " (code "settings.json") "'s " (code "\"ctrl+tab\": \"plugin.ekko.swap_sides\"") " is dropped — a Tern preset owns ctrl+tab (\"plugin bind left out: the preset binds these keys\"), so that bind never worked."]
            ["23:12 Answered \"why can't a plugin do the deck?\" by measuring it in a scratch tab (two " (code "sh") " panes, tab 674309865501, now closed; " (code "ekko.css") " restored from backup and plugin reloaded, nothing left behind): - With CSS " (code "section.tn-pane.on { position: fixed; left: 349px; width: 2174px; height: 1388px }") " and " (code "section.tn-pane.dim { left: -3000px; ... }") ", the pane " (strong "boxes") " obeyed (front [349,0,2174,1388], back [-3000,0,2174,1388], both visible=true) — but both " (strong "PTY grids stayed 95×63") ". Tern sizes a pane from its own split math, not from the DOM box, so CSS can move a pane but cannot give it a full-size grid or keep a full-size card off-screen. The app only gives a full grid to panes in the tab's split tree, and everything in the tree is tiled; removing one from the tree is " (code "park") ", which reflows it on return. That single missing input is the deck. - " (code "tern ctl css reload") " reports " (code "{\"reloaded\":[],\"unchanged\":0}") " for an edited " (em "plugin") " stylesheet — plugin CSS needs " (code "tern plugin reload <id>") ". - " (code "tern inspect --json") " lists every pane in every tab with " (code "cols") "/" (code "rows") ", shown or not; " (code "tern ctl state") " only describes the " (em "shown") " tab of that window. - " (code "cx.layout:new_tab(launch, reveal)") " returns the new " (strong "pane") " id, not the tab id; " (code "cx.layout:split(target, dir, {command=...})") " is how to get a plain shell pane."]
          ])
        ])
        generators.markdown));
      "carly/memory/2026-10-30.md" = generators.sourceFile "2026-10-30.md" (generators.markdown.render (({
          blank,
          bullets,
          code,
          heading,
          ...
        }: [
          (heading 1 "2026-10-30")
          blank
          (bullets [
            ["04:04 - Conversation closed on the deck idea. Shipped today in " (code "~/dev/developing/tern-ekko/window.luau") ": status-line deck indicator (" (code "N/M name ●") ", clickable) + Cards picker (" (code "plugin.ekko.cards") ", Ctrl-P c), and a load-time tick so the cpu/mem/gpu stats survive " (code "tern plugin reload") ". Open follow-ups: (1) test whether a hidden picture-in-picture pane keeps its grid size — if yes, PiP is the deck primitive Tern lacks; (2) offered the two-column deck (second window on its own session, tomoe-tiled, ~900 MiB); (3) " (code "ctrl+tab") " in settings.json is dropped by a Tern preset, so it never worked; (4) the DECK agent still awaits his call on trimming Tern's sidebar header (hide " (code "button.nav-head") " and/or " (code "div.tn-vt-find") "); (5) leftover junk session copy " (code "~/.omp/agent/sessions/-tmp/2026-10-30T02-58-23-697Z_*") " from my bad split, still undeleted."]
          ])
        ])
        generators.markdown));
      "plugins/tern-lua.path" = pkgs.writeText "tern-lua.path" "${ternLuaPlugin}\n";
      "plugins/agent-tabs/plugin.toml" = ./config/plugins/agent-tabs/plugin.toml;
      "plugins/agent-tabs/window.luau" = ./config/plugins/agent-tabs/window.luau;
      "plugins/lockdown/plugin.toml" = ./config/plugins/lockdown/plugin.toml;
      "plugins/lockdown/window.luau" = lockdownWindowLuau;
      "plugins/lockdown/lockdown.css" = ./config/plugins/lockdown/lockdown.css;
      "plugins/dock-capsule/plugin.toml" = ./config/plugins/dock-capsule/plugin.toml;
      "plugins/dock-capsule/window.luau" = ./config/plugins/dock-capsule/window.luau;
      "plugins/dock-capsule/capsule.css" = ./config/plugins/dock-capsule/capsule.css;
      "plugins/dock-capsule/dock.css" = ./config/plugins/dock-capsule/dock.css;
      "plugins/chat-bubbles/plugin.toml" = ./config/plugins/chat-bubbles/plugin.toml;
      "plugins/chat-bubbles/window.luau" = ./config/plugins/chat-bubbles/window.luau;
      "plugins/chat-bubbles/chat.css" = ./config/plugins/chat-bubbles/chat.css;
      "plugins/no-turn-usage/plugin.toml" = ./config/plugins/no-turn-usage/plugin.toml;
      "plugins/no-turn-usage/window.luau" = ./config/plugins/no-turn-usage/window.luau;
      "plugins/no-turn-usage/turn-usage.css" = ./config/plugins/no-turn-usage/turn-usage.css;
      "plugins/block-menu/plugin.toml" = ./config/plugins/block-menu/plugin.toml;
      "plugins/block-menu/window.luau" = generators.sourceFile "window.luau" (generators.luau.render (({
          PickItem,
          WindowCx,
          blank,
          comment,
          dot,
          field,
          fn,
          for,
          if',
          ifElse,
          infix,
          ipairs,
          local,
          localFunction,
          nil,
          not,
          opt,
          return,
          rows,
          str,
          string,
          table,
          table',
          tern,
          type',
          typed,
          ...
        }: ({
          blocks,
          agents,
          launch,
          menu,
        }: [
          (comment "--!strict")
          blank
          (local blocks (rows (table [
            (table [(field "label" (str "Terminal")) (field "detail" (str "shell block")) (field "icon" (str "terminal")) (field "action" (str "new_shell_block"))])
          ])))
          blank
          (local agents (rows (table [
            (table [(field "label" (str "omp")) (field "icon" (str "app-omp")) (field "command" (str "omp"))])
            (table [(field "label" (str "Claude Code")) (field "icon" (str "app-claude")) (field "command" (str "tern acp claude"))])
          ])))
          blank
          (localFunction launch [{cx = WindowCx;} {command = string;}] ({
            cx,
            command,
          }: [
            [(dot cx "layout:new_tab") (table [(field "command" command)])]
          ]))
          blank
          (localFunction menu [{cx = WindowCx;}] ({
            cx,
            items,
            custom,
          }: [
            (local (typed items (table [PickItem])) (table []))
            (for [{_ = null;} {row = null;}] [ipairs blocks] ({
              _,
              row,
            }: [
              [
                (dot table' "insert")
                items
                (rows (table [
                  (field "label" (dot row "label"))
                  (field "detail" (dot row "detail"))
                  (field "group" (str "Blocks"))
                  (field "icon" (dot row "icon"))
                  (field "action" (dot row "action"))
                ]))
              ]
            ]))
            (for [{_ = null;} {row = null;}] [ipairs agents] ({
              _,
              row,
            }: [
              [
                (dot table' "insert")
                items
                (rows (table [
                  (field "label" (dot row "label"))
                  (field "group" (str "Agents"))
                  (field "icon" (dot row "icon"))
                  (field "command" (dot row "command"))
                ]))
              ]
            ]))
            (local custom [(dot cx "settings:get") (str "agents.custom")])
            (if' (infix [[type' custom] "==" (str "table")]) [
              (for [{_ = null;} {entry = null;}] [ipairs custom] ({
                _,
                entry,
                name,
                command,
              }: [
                (local name (infix [[type' entry] "==" (str "table") "and" (dot entry "name") "or" nil]))
                (local command (infix [[type' entry] "==" (str "table") "and" (dot entry "command") "or" nil]))
                (if' (infix [[type' name] "==" (str "string") "and" [type' command] "==" (str "string") "and" name "~=" (str "") "and" command "~=" (str "")]) [
                  [
                    (dot table' "insert")
                    items
                    (rows (table [
                      (field "label" name)
                      (field "group" (str "Agents"))
                      (field "icon" (str "puzzle"))
                      (field "command" command)
                    ]))
                  ]
                ])
              ]))
            ])
            [(dot table' "insert") items (table [(field "label" (str "Carly")) (field "group" (str "Agents")) (field "icon" (str "sparkle")) (field "action" (str "new_carly_block"))])]
            (for [{_ = null;} {block = null;}] [ipairs [(dot cx "session:block_types")]] ({
              _,
              block,
            }: [
              (if' (infix [(dot block "palette") "and" (dot block "kind") "~=" (str "canvas") "and" (dot block "kind") "~=" (str "tern.canvas")]) [
                [
                  (dot table' "insert")
                  items
                  (rows (table [
                    (field "label" (dot block "title"))
                    (field "detail" (dot block "kind"))
                    (field "group" (str "Plugins"))
                    (field "icon" (dot block "icon"))
                    (field "kind" (dot block "kind"))
                  ]))
                ]
              ])
            ]))
            [
              (rows (dot [(dot cx ":pick") (table [(field "items" items) (field "placeholder" (str "New block")) (field "icon" (str "plus")) (field "action" (str "create"))])] ":next"))
              (fn [{item = opt PickItem;} {_err = opt string;} {fresh = opt WindowCx;}] ({
                item,
                _err,
                fresh,
                next_cx,
              }: [
                (if' (not item) [
                  return
                ])
                (local next_cx (infix [fresh "or" cx]))
                (ifElse (dot item "command") [
                    [launch next_cx (dot item "command")]
                  ] (ifElse (dot item "kind") [
                      [(dot next_cx ":new_block") (dot item "kind") nil (str "tab")]
                    ] (if' (dot item "action") [
                      [(dot next_cx ":action") (dot item "action")]
                    ])))
              ]))
            ]
          ]))
          blank
          [
            (dot tern "command")
            (rows (table [
              (field "id" (str "new_block"))
              (field "title" (str "New block…"))
              (field "icon" (str "plus"))
              (field "keys" (table [(str "ctrl+n")]))
              (field "run" menu)
            ]))
          ]
        ]))
        generators.luau));
      "plugins/tab-order/plugin.toml" = ./config/plugins/tab-order/plugin.toml;
      "plugins/tab-order/window.luau" = generators.sourceFile "window.luau" (generators.luau.render (({
          FocusEvent,
          TabEvent,
          TabInfo,
          WindowCx,
          assign,
          blank,
          comment,
          dot,
          fn,
          for,
          if',
          infix,
          ipairs,
          local,
          localFunction,
          nil,
          not,
          number,
          opt,
          return,
          str,
          tern,
          tuple,
          typed,
          ...
        }: ({
          last,
          previous,
          note,
          focused_tab,
          tab_info,
          place,
        }: [
          (comment "--!strict")
          blank
          (local (typed last (opt number)) nil)
          (local (typed previous (opt number)) nil)
          blank
          (localFunction note [{id = opt number;}] ({id}: [
            (if' (infix [id "and" id "~=" last]) [
              (assign previous last)
              (assign last id)
            ])
          ]))
          blank
          (localFunction focused_tab (typed [{cx = WindowCx;}] (opt number)) ({
            cx,
            pane,
          }: [
            (local pane [(dot cx "session:focused")])
            (return (infix [pane "and" [(dot cx "session:tab_of") pane] "or" nil]))
          ]))
          blank
          (localFunction tab_info (typed [{cx = WindowCx;} {id = number;}] (opt TabInfo)) ({
            cx,
            id,
          }: [
            (for [{_ = null;} {info = null;}] [ipairs [(dot cx "session:tabs")]] ({
              _,
              info,
            }: [
              (if' (infix [(dot info "id") "==" id]) [
                (return info)
              ])
            ]))
            (return nil)
          ]))
          blank
          (localFunction place [{cx = WindowCx;} {id = number;} {anchor = opt number;}] ({
            cx,
            id,
            anchor,
            info,
            at,
          }: [
            (if' (infix [(not anchor) "or" anchor "==" id]) [
              return
            ])
            (local info [tab_info cx id])
            (local at [tab_info cx anchor])
            (if' (infix [(not info) "or" (not at) "or" (dot info "session") "~=" (dot at "session")]) [
              return
            ])
            (if' (infix [(dot info "position") ">" (dot at "position") "+" 1]) [
              [(dot cx "layout:order_tab") id (infix [(dot at "position") "+" 1])]
            ])
          ]))
          blank
          [
            (dot tern "on")
            (str "window_start")
            (fn [{cx = WindowCx;}] ({cx}: [
              (assign [last previous] (tuple [nil nil]))
              [note [focused_tab cx]]
            ]))
          ]
          blank
          [
            (dot tern "on")
            (str "focus")
            (fn [{ev = FocusEvent;}] ({ev}: [
              [note (dot ev "tab")]
            ]))
          ]
          blank
          [
            (dot tern "timer")
            0
            (fn [{cx = opt WindowCx;}] ({cx}: [
              [note (infix [cx "and" [focused_tab cx]])]
            ]))
          ]
          blank
          [
            (dot tern "on")
            (str "tab_created")
            (fn [{ev = TabEvent;} {cx = WindowCx;}] ({
              ev,
              cx,
            }: [
              (if' (infix [[focused_tab cx] "~=" (dot ev "tab")]) [
                return
              ])
              [place cx (dot ev "tab") (infix [last "==" (dot ev "tab") "and" previous "or" last])]
            ]))
          ]
        ]))
        generators.luau));
      "settings.json" = ternSettingsJson;
    }
    // lib.mapAttrs (name: path: builtins.toFile (builtins.baseNameOf name) "${path}\n") pluginPaths;

  devTree = "${config.user.homeDirectory}/dev";

  devLinks = lib.filterAttrs (_: path: lib.hasPrefix "${devTree}/" path) pluginPaths;

  orphans =
    if lib.hasAttr devTree config.fileSystems
    then {}
    else devLinks;

  activeConfigFiles =
    if config.user.tools.tern.plugins.enable
    then removeAttrs configFiles (lib.attrNames orphans)
    else lib.filterAttrs (name: _: !lib.hasPrefix "plugins/" name) configFiles;

  files =
    lib.mapAttrs' (name: file: let
      managed = name == "settings.json" || lib.hasPrefix "plugins/" name;
    in
      lib.nameValuePair ".config/tern/${name}" {
        type = "copy";
        clobber = managed;
        force = managed;
        permissions = "0644";
        source = file;
      })
    activeConfigFiles
    // lib.mapAttrs' (name: _:
      lib.nameValuePair ".config/tern/${name}" {
        type = "delete";
        force = false;
      })
    orphans;

  ternPeers = {
    y0usaf-desktop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF6ZHkn1pACV406TM5yUCRt/874vybgpUW3sUKka9nAC y0usaf@y0usaf-desktop";
    tern-desktop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBpNR9XkPWTZalt/b4kOcS9RzeposwLvNZhHuf176PTZ tern@y0usaf-desktop";
    y0usaf-server = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINjN9qndKm1iN0ctrucDNRBkfcZqC7zbRKR8SCD9E7KW y0usaf@y0usaf-server";
    y0usaf-framework = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK9Vm7VOl8yfl6Yk0PhItA6rXOq62te+K1P4GHFw4fjM y0usaf@y0usaf-framework";
    tern-framework = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINE00yNFJPR2AJxn/5dQ5a+1/GQmdf/k+YcJYqEIiCJW tern@y0usaf-framework";
    android-phone = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIInIo3JhZHnt9L/JFYBy6R8Ig059z/ueGUMuR9/HUefI y0usaf@android-phone";
    tern-mobile = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB699WffLJx+/ZG1t4FRAJUhtkyG4eIQr2yL/8Z/ePIG tern@localhost";
  };

  ternMeshHosts = {
    y0usaf-desktop = {
      label = "desktop";
      endpoint = "cb8f36476b6f99e062c06559f8f244f83b05372e9b0d085fd4fdf01c58035f89";
      fingerprint = "SHA256:D783p6f2UbzzNap190f5pdBmO+NrzkNqGPLBocAJUfk";
      ip = config.tailnet.addresses.y0usaf-desktop;
    };
    y0usaf-server = {
      label = "server";
      endpoint = "aa0bceb7e0146c955866301fbe584d03fd55455cdc8ff021dce829a673768797";
      fingerprint = "SHA256:vzWu92cIQa1j69TDKyWgy1HVkOruXEedEz1xSa8WyeQ";
      ip = config.tailnet.addresses.y0usaf-server;
    };
  };

  otherMeshHosts = lib.removeAttrs ternMeshHosts [config.networking.hostName];

  waitForMount = path: ''
    if [ "$(${pkgs.util-linux}/bin/findmnt -n -o FSTYPE --target "${config.user.homeDirectory}" 2>/dev/null || true)" = "tmpfs" ]; then
      for _ in $(seq 1 20); do
        ${pkgs.util-linux}/bin/findmnt -n -o TARGET --mountpoint "${path}" >/dev/null 2>&1 && break
        sleep 0.5
      done
    fi
  '';

  remoteServe = pkgs.writeShellScript "tern-remote-serve" ''
    set -eu
    export PATH=${lib.makeBinPath [pkgs.coreutils]}
    ${waitForMount "${config.user.homeDirectory}/.config/tern"}
    ${waitForMount "${config.user.homeDirectory}/.local/state/tern"}
    exec ${package}/bin/tern remote serve --user --state-dir ${config.user.homeDirectory}/.config/tern
  '';

  seedAuthorizedKeys =
    pkgs.writeShellScript "tern-seed-authorized-keys" ''
      set -eu
      export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.gawk]}
      ${waitForMount "${config.user.homeDirectory}/.ssh"}
      ${waitForMount "${config.user.homeDirectory}/.config/tern"}
      dir="$HOME/.ssh"
      mkdir -p "$dir"
      chmod 0700 "$dir"
      auth="$dir/authorized_keys"
      touch "$auth"
      chmod 0600 "$auth"
      add_key() {
        kind="''${1%% *}"
        blob="$(printf '%s' "$1" | cut -d' ' -f2)"
        if awk -v k="$kind" -v b="$blob" '$1 == k && $2 == b { found = 1 } END { exit !found }' "$auth"; then
          return 0
        fi
        printf '%s\n' "$1" >> "$auth"
      }
      ${lib.concatMapStringsSep "
" (key: "add_key '${key}'") (lib.attrValues (lib.removeAttrs ternPeers [config.networking.hostName]))}

      tern_dir="$HOME/.config/tern"
      mkdir -p "$tern_dir"
      hosts="$tern_dir/hosts"
      touch "$hosts"
      chmod 0644 "$hosts"
      known="$tern_dir/known_hosts"
      touch "$known"
      chmod 0600 "$known"
      add_host() {
        spec="$1"
        label="$2"
        if awk -v s="$spec" '$1 == s { found = 1 } END { exit !found }' "$hosts"; then
          return 0
        fi
        printf '%s\t%s\n' "$spec" "$label" >> "$hosts"
      }
      add_known() {
        addr="$1"
        fp="$2"
        if awk -v a="$addr" -v f="$fp" '$1 == a && $2 == f { ok = 1 } $1 == a && $2 != f { bad = 1 } END { exit !(ok && !bad) }' "$known"; then
          return 0
        fi
        tmp="$(mktemp "$tern_dir/.known_hosts.XXXXXX")"
        chmod 0600 "$tmp"
        awk -v a="$addr" '$1 != a { print }' "$known" > "$tmp"
        printf '%s %s\n' "$addr" "$fp" >> "$tmp"
        mv "$tmp" "$known"
      }
      ${lib.concatStringsSep "
" (lib.mapAttrsToList (hostName: peer: ''
            add_host '${config.user.name}@${peer.endpoint}' '${peer.label}'
            add_known '${peer.endpoint}' '${peer.fingerprint}'
            add_known '${peer.ip}:8376' '${peer.fingerprint}'
            add_known '${hostName}:8376' '${peer.fingerprint}'
          '')
          otherMeshHosts)}
    '';
in {
  options.user.tools.tern.plugins.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
  };

  config = {
    environment.variables.GIO_EXTRA_MODULES = lib.mkDefault "${pkgs.glib-networking}/lib/gio/modules";
    system.build.tern = package;

    user.persist.directories = [
      ".config/tern"
      ".local/state/tern"
      ".local/state/brain"
      ".local/state/cmus-tsp"
      ".local/state/so.stencil.tern"
    ];

    user.files = files // carlyOmp;

    finix.persistence.homeServices = ["tern-remote"];

    finit = {
      tasks.tern-authorized-keys = {
        description = "seed ~/.ssh/authorized_keys for tern remote (${config.user.name})";
        user = config.user.name;
        conditions = lib.optional (config.finix.persistence.homeCondition != null) config.finix.persistence.homeCondition;
        environment.HOME = config.user.homeDirectory;
        command = seedAuthorizedKeys;
      };

      services.tern-remote = {
        description = "Tern remote sessions (${config.user.name})";
        user = config.user.name;
        environment = {
          HOME = config.user.homeDirectory;
          XDG_RUNTIME_DIR = config.user.runtimeDir;
        };
        command = remoteServe;
        conditions = ["net/lo/up" config.user.runtimeDirReady];
        log = true;
      };
    };

    environment.systemPackages = [package cmusTsp];
  };
}
