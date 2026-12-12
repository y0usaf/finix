{
  ablit,
  config,
  lib,
  pkgs,
  flakeInputs,
  inputPackages,
  generators,
  ...
}: let
  inherit (inputPackages.oh-my-pi) omp;
  catalog = config.user.dev.modelCatalog;
  secrets = ./secrets;
  extDir = "${config.users.users.${config.user.name}.home}/.omp/agent/ext";
  extLinks = {
    pi-chronobreak = "${flakeInputs.pi-chronobreak}";
    pi-donsetch = "${inputPackages.pi-donsetch.default}";
    "msg-timestamps.ts" = ./msg-timestamps.ts;
    "message-interrupts.ts" = ./message-interrupts.ts;
    "crest-reroute.ts" = ./crest-reroute.ts;
    "subq.ts" = ./subq.ts;
    "tools.ts" = ./tools.ts;
    "agy.ts" = ./agy/extension.ts;
    "board.ts" = config.user.dev.ompBoard.extension;
    "box-commands.ts" = generators.sourceFile "box-commands.ts" (generators.ts.render (({
        Boolean,
        Bun,
        Promise,
        Response,
        String,
        array,
        arrow,
        async,
        await,
        blank,
        call,
        const,
        default,
        dot,
        export,
        fn,
        idx,
        if',
        import',
        infix,
        new,
        not,
        obj,
        prop,
        regex,
        return,
        return',
        rows,
        spaces,
        spread,
        str,
        sub,
        ternary,
        tpl,
        ...
      }: (spaces 2 ({
        homedir,
        usage,
        expand,
        ompBox,
        boxCommands,
      }: [
        (import' [homedir] (str "node:os"))
        blank
        (const usage (str "usage: /box [list | add PATH [--copy] | rm NAME | reconcile]"))
        blank
        ({value}: (fn expand [value] [
          (if' (infix [value "===" (str "~")]) (return (call homedir [])))
          (if' (call (dot value "startsWith") [(str "~/")]) (return (tpl [(sub (call homedir [])) "/" (sub (call (dot value "slice") [2]))])))
          (return value)
        ]))
        blank
        (async ({
          args,
          proc,
          stdout,
          stderr,
          code,
        }: (fn ompBox [args] [
          (const proc (call (dot Bun "spawn") [(array [(str "omp-box") (spread args)]) (obj [(prop "stdout" (str "pipe")) (prop "stderr" (str "pipe"))])]))
          (const (array [stdout stderr code]) (await (call (dot Promise "all") [
            (array (rows [
              (call (dot (new Response [(dot proc "stdout")]) "text") [])
              (call (dot (new Response [(dot proc "stderr")]) "text") [])
              (dot proc "exited")
            ]))
          ])))
          (return (obj [(prop "ok" (infix [code "===" 0])) (prop "text" (call (dot (ternary (infix [code "===" 0]) stdout (infix [stderr "||" stdout])) "trim") []))]))
        ])))
        blank
        (export (default ({pi}: (fn boxCommands [pi] [
          (call (dot pi "setLabel") [(str "Box access")])
          blank
          (call (dot pi "registerCommand") [
            (str "box")
            (obj (rows [
              (prop "description" (str "Manage what omp-box shares: list, add, copy, remove, reconcile"))
              (prop "handler" (async ({
                args,
                ctx,
                action,
                rest,
              }: (arrow [args ctx] [
                (const (array [action (spread rest)]) (call (dot (call (dot (call (dot (call String [(infix [args "??" (str "")])]) "trim") []) "split") [(regex "\\s+" "")]) "filter") [Boolean]))
                blank
                (if' (infix [(not action) "||" action "===" (str "list")]) ({result}: [
                  (const result (await (call ompBox [(array [(str "list")])])))
                  (call (dot ctx "ui.notify") [(infix [(dot result "text") "||" (str "no grants")]) (ternary (dot result "ok") (str "info") (str "error"))])
                  return'
                ]))
                blank
                (if' (infix [action "===" (str "add")]) ({
                  copy,
                  path,
                  boxArgs,
                  result,
                }: [
                  (const copy (call (dot rest "includes") [(str "--copy")]))
                  (const path (call (dot rest "find") [({value}: (arrow value (infix [value "!==" (str "--copy")])))]))
                  (if' (not path) [
                    (call (dot ctx "ui.notify") [usage (str "info")])
                    return'
                  ])
                  (const boxArgs (array [(str "add") (call expand [path])]))
                  (if' copy (call (dot boxArgs "push") [(str "--copy")]))
                  (const result (await (call ompBox [boxArgs])))
                  (call (dot ctx "ui.notify") [(infix [(dot result "text") "||" usage]) (ternary (dot result "ok") (str "info") (str "error"))])
                  return'
                ]))
                blank
                (if' (infix [action "===" (str "rm")]) ({
                  name,
                  result,
                }: [
                  (const name (idx rest 0))
                  (if' (not name) [
                    (call (dot ctx "ui.notify") [usage (str "info")])
                    return'
                  ])
                  (const result (await (call ompBox [(array [(str "rm") name])])))
                  (call (dot ctx "ui.notify") [(infix [(dot result "text") "||" usage]) (ternary (dot result "ok") (str "info") (str "error"))])
                  return'
                ]))
                blank
                (if' (infix [action "===" (str "reconcile")]) ({result}: [
                  (const result (await (call ompBox [(array [(str "reconcile")])])))
                  (call (dot ctx "ui.notify") [(infix [(dot result "text") "||" (str "grants reconciled")]) (ternary (dot result "ok") (str "info") (str "error"))])
                  return'
                ]))
                blank
                (call (dot ctx "ui.notify") [usage (str "info")])
              ]))))
            ]))
          ])
        ]))))
      ])))
      generators.ts));
    "cwd.ts" = generators.sourceFile "cwd.ts" (generators.ts.render (({
        String,
        arrow,
        async,
        blank,
        call,
        const,
        default,
        dot,
        export,
        fn,
        import',
        infix,
        obj,
        optIdx,
        prop,
        regex,
        return,
        rows,
        str,
        sub,
        ternary,
        tpl,
        undefined,
        ...
      }: ({
        buildDirectoryArgumentCompletions,
        cwd,
      }: [
        (import' [buildDirectoryArgumentCompletions] (str "@oh-my-pi/pi-coding-agent/slash-commands/builtin-completions"))
        blank
        (export (default ({pi}: (fn cwd [pi] [
          (call (dot pi "setLabel") [(str "Working directory")])
          blank
          (call (dot pi "on") [
            (str "input")
            (async ({
              event,
              dir,
            }: (arrow event [
              (const dir (optIdx (call (dot (regex "^\\/cwd\\s+(\\S[\\s\\S]*)$" "") "exec") [(call (dot (call String [(infix [(dot event "text") "??" (str "")])]) "trim") [])]) 1))
              (return (ternary dir (obj [(prop "text" (tpl ["/move " (sub dir)]))]) undefined))
            ])))
          ])
          blank
          (call (dot pi "registerCommand") [
            (str "cwd")
            (obj (rows [
              (prop "description" (str "Show the working directory; /cwd DIR moves the session there, as /move does"))
              (prop "getArgumentCompletions" (call buildDirectoryArgumentCompletions []))
              (prop "handler" (async ({
                _args,
                ctx,
              }: (arrow [_args ctx] [
                (call (dot ctx "ui.notify") [(call (dot ctx "sessionManager.getCwd") []) (str "info")])
              ]))))
            ]))
          ])
        ]))))
      ]))
      generators.ts));
    secrets = "${secrets}";
    "crest-auth.ts" = generators.sourceFile "crest-auth.ts" (generators.ts.render (({
        Array,
        Bun,
        Error,
        JSON,
        Map,
        Number,
        Object,
        Parameters,
        Promise,
        Readonly,
        Record,
        Response,
        Set,
        String,
        array,
        arrayOf,
        arrow,
        async,
        await,
        below,
        blank,
        call,
        const,
        continue,
        default,
        dot,
        export,
        fn,
        forOf,
        generic,
        globalThis,
        idx,
        if',
        import',
        infix,
        interface,
        method,
        new,
        not,
        null',
        number,
        obj,
        opt,
        prop,
        return,
        return',
        rows,
        spread,
        str,
        string,
        sub,
        ternary,
        throw',
        tpl,
        typeOnly,
        typed,
        typeof,
        undefined,
        unknown,
        void,
        while,
        ...
      }: ({
        Api,
        Model,
        streamSimple,
        ProviderHttpError,
        ExtensionAPI,
        ExtensionContext,
        CHAT_KINDS,
        WIRES,
        Token,
        Entry,
        crestAuth,
        token,
        entries,
        signedIn,
        credential,
        routed,
        crest,
      }: [
        (import' [(typeOnly Api) (typeOnly Model) streamSimple] (str "@oh-my-pi/pi-ai"))
        (import' [ProviderHttpError] (str "@oh-my-pi/pi-ai/error"))
        (import' (typeOnly [ExtensionAPI ExtensionContext]) (str "@oh-my-pi/pi-coding-agent"))
        blank
        (const (typed CHAT_KINDS (generic Readonly [(generic Record [string true])])) (obj [(prop "chat" true) (prop "tiny" true)]))
        blank
        (const (typed WIRES (generic Map [string (generic Map [string (generic Model [Api])])])) (new (generic Map [string (generic Map [string (generic Model [Api])])]) []))
        blank
        (interface Token [
          (typed (opt "login") string)
          (typed (opt "secret") string)
          (typed (opt "error") string)
          (typed (opt "retry") number)
          (typed (opt "project") string)
        ])
        blank
        (interface Entry [
          (typed "name" string)
          (typed "kind" string)
          (typed (opt "provider") string)
        ])
        blank
        (async ({
          args,
          child,
          stdout,
          stderr,
          code,
        }: (fn crestAuth (typed [(typed (spread args) (arrayOf string))] (generic Promise [string])) [
          (const child (call (dot Bun "spawn") [(array [(str "crest-auth") (str "json") (spread args)]) (obj [(prop "stdout" (str "pipe")) (prop "stderr" (str "pipe"))])]))
          (const (array [stdout stderr code]) (await (call (dot Promise "all") [
            (array (rows [
              (call (dot (new Response [(dot child "stdout")]) "text") [])
              (call (dot (new Response [(dot child "stderr")]) "text") [])
              (dot child "exited")
            ]))
          ])))
          (if' (infix [code "!==" 0]) (throw' (new Error [(tpl ["crest-auth json " (sub (call (dot args "join") [(str " ")])) ": " (sub (call (dot stderr "trim") []))])])))
          (return stdout)
        ])))
        blank
        (async ({
          provider,
          model,
          value,
          secret,
          error,
          status,
          cooling,
        }: (fn token (typed [(typed provider string) (typed model string)] (generic Promise [Token])) [
          (const (typed value (generic Record [string unknown])) (call (dot JSON "parse") [(await (call crestAuth [(str "token") provider model]))]))
          (const secret (ternary (infix [(typeof (dot value "access")) "===" (str "string")]) (dot value "access") (ternary (infix [(typeof (dot value "key")) "===" (str "string")]) (dot value "key") undefined)))
          (const error (ternary (infix [(typeof (dot value "error")) "===" (str "string")]) (dot value "error") undefined))
          (const status (infix [(dot value "http_status") "??" (dot value "status")]))
          (const cooling (infix (rows [
            status "===" 429 "&&"
            (typeof (dot value "retry")) "===" (str "number") "&&"
            (call (dot Number "isSafeInteger") [(dot value "retry")]) "&&"
            (dot value "retry") ">" 0 "&&"
            [(dot value "reason") "===" undefined "||" (dot value "reason") "===" (str "limit")]
          ])))
          (if' (infix [secret "===" undefined "&&" (not cooling)]) (throw' (new Error [(infix [error "??" (tpl ["crest-auth json token " (sub provider) ": no credential"])])])))
          (return (obj (rows [
            (prop "login" (ternary (infix [(typeof (dot value "login")) "===" (str "string")]) (dot value "login") undefined))
            secret
            (prop "project" (ternary (infix [(typeof (dot value "project")) "===" (str "string")]) (dot value "project") undefined))
            error
            (prop "retry" (ternary (infix [(typeof (dot value "retry")) "===" (str "number")]) (dot value "retry") undefined))
          ])))
        ])))
        blank
        (async ({value}: (fn entries (typed [] (generic Promise [(arrayOf Entry)])) [
          (const (typed value unknown) (call (dot JSON "parse") [(await (call crestAuth [(str "list")]))]))
          (if' (infix [(typeof value) "!==" (str "object") "||" value "===" null' "||" (not (infix [(str "logins") "in" value])) "||" (not (call (dot Array "isArray") [(dot value "logins")]))]) [
            (throw' (new Error [(str "crest-auth json list: no logins")]))
          ])
          (return (call (dot value "logins.flatMap") [
            ({entry}: (arrow [(typed entry unknown)] (below (ternary (infix (rows [
              (typeof entry)
              "==="
              (str "object")
              "&&"
              entry
              "!=="
              null'
              "&&"
              (str "name")
              "in"
              entry
              "&&"
              (typeof (dot entry "name"))
              "==="
              (str "string")
              "&&"
              (str "kind")
              "in"
              entry
              "&&"
              (typeof (dot entry "kind"))
              "==="
              (str "string")
            ])) (below (array [(obj [(prop "name" (dot entry "name")) (prop "kind" (dot entry "kind")) (prop "provider" (ternary (infix [(typeof (dot entry "provider")) "===" (str "string")]) (dot entry "provider") undefined))])])) (below (array []))))))
          ]))
        ])))
        blank
        (async ({providers}: (fn signedIn (typed [] (generic Promise [(generic Set [string])])) [
          (const providers (new (generic Set [string]) []))
          ({entry}: (forOf entry (await (call entries [])) [
            (call (dot providers "add") [(ternary (infix [(dot entry "kind") "===" (str "login")]) (str "anthropic") (ternary (infix [(dot entry "kind") "===" (str "oauth")]) (infix [(dot entry "provider") "??" (dot entry "name")]) (dot entry "name")))])
          ]))
          (return providers)
        ])))
        blank
        ({
          provider,
          model,
        }: (fn credential [(typed provider string) (typed model string)] [
          (return (async ({next}: (arrow [] [
            (const next (await (call token [provider model])))
            (if' (infix [(dot next "secret") "===" undefined]) (throw' (new ProviderHttpError [
              (tpl ["usage_limit_reached: " (sub (infix [(dot next "error") "??" provider]))])
              429
              (obj [(prop "code" (str "usage_limit_reached")) (prop "headers" (new (dot globalThis "Headers") [(obj [(prop (str "retry-after") (call String [(dot next "retry")]))])]))])
            ])))
            (return (ternary (infix [provider "===" (str "google-gemini-cli")]) (call (dot JSON "stringify") [(obj [(prop "token" (dot next "secret")) (prop "projectId" (dot next "project"))])]) (dot next "secret")))
          ]))))
        ]))
        blank
        ({
          provider,
          model,
        }: (fn routed [(typed provider string) (typed model string)] [
          (return (async ({
            args,
            input,
            init,
            headers,
            carrier,
          }: (arrow (typed [(typed (spread args) (generic Parameters [(typeof (dot globalThis "fetch"))]))] (generic Promise [Response])) [
            (const (array [input init]) args)
            (const headers (new (dot globalThis "Headers") [(dot init "?.headers")]))
            (const carrier (call (dot (array [(str "x-api-key") (str "authorization")]) "find") [({name}: (arrow [name] (below (call (dot headers "has") [name]))))]))
            (if' (infix [carrier "===" undefined]) (return (call (dot globalThis "fetch") [input init])))
            (while true ({
              next,
              response,
              coolArgs,
              verdict,
            }: [
              (const next (await (call token [provider model])))
              (if' (infix [(dot next "secret") "===" undefined]) [
                (return (new Response [
                  (call (dot JSON "stringify") [(obj [(prop "type" (str "error")) (prop "error" (obj [(prop "type" (str "rate_limit_error")) (prop "code" (str "usage_limit_reached")) (prop "message" (dot next "error"))]))])])
                  (obj [(prop "status" 429) (prop "headers" (obj [(prop (str "content-type") (str "application/json")) (prop (str "retry-after") (call String [(dot next "retry")]))]))])
                ]))
              ])
              (call (dot headers "set") [carrier (ternary (infix [carrier "===" (str "authorization")]) (tpl ["Bearer " (sub (dot next "secret"))]) (dot next "secret"))])
              (const response (await (call (dot globalThis "fetch") [input (obj [(spread init) headers])])))
              (if' (infix [(dot response "ok") "||" (dot next "login") "===" undefined]) (return response))
              (const coolArgs (array [
                (str "cool")
                (dot next "login")
                model
                (call String [(dot response "status")])
                (spread (call (dot (array [(spread (dot response "headers"))]) "map") [
                  ({
                    name,
                    value,
                  }: (arrow [(array [name value])] (below (tpl [(sub name) "=" (sub value)]))))
                ]))
              ]))
              (if' (infix [(dot response "status") "===" 403]) ({body}: [
                (const body (await (call (dot (call (dot response "clone") []) "text") [])))
                (if' (call (dot body "includes") [(str "oauth_not_allowed_for_organization")]) (call (dot coolArgs "push") [(str "--body") body]))
              ]))
              (const (typed verdict (generic Record [string unknown])) (call (dot JSON "parse") [
                (await (call crestAuth [(spread coolArgs)]))
              ]))
              (if' (infix [(dot verdict "retry") "!==" true "&&" (dot verdict "limited") "!==" true]) (return response))
              (await (call (dot response "body?.cancel") []))
            ]))
          ]))))
        ]))
        blank
        (export (default (async ({
          pi,
          key,
          route,
          adopt,
        }: (fn crest (typed [(typed pi ExtensionAPI)] (generic Promise [void])) [
          (const key ({provider}: (arrow (typed [(typed provider string)] string) (below (tpl ["!crest-auth json token " (sub provider) " | jq -er '.access // .key' || echo crest-unavailable"])))))
          ({provider}: (forOf provider (await (call signedIn [])) [
            (if' (not (call (dot WIRES "has") [provider])) (call (dot WIRES "set") [provider (new Map [])]))
            (call (dot pi "registerProvider") [provider (obj [(prop "apiKey" (call key [provider]))])])
          ]))
          (const route ({
            provider,
            api,
            wire,
            models,
          }: (arrow (typed [(typed provider string)] void) [
            (const api (tpl ["crest-" (sub provider)]))
            (const wire (infix [(call (dot WIRES "get") [provider]) "??" (new Map [])]))
            (const models (array [(spread (call (dot wire "values") []))]))
            (call (dot pi "registerProvider") [
              provider
              (obj (rows [
                (prop "baseUrl" (dot (idx models 0) "?.baseUrl"))
                (prop "apiKey" (call key [provider]))
                api
                (prop "models" (call (dot models "map") [({model}: (arrow [model] (ternary (call (dot Object "hasOwn") [CHAT_KINDS (infix [(dot model "kind") "??" (str "chat")])]) (obj [(spread model) api]) model)))]))
                (prop "streamSimple" ({
                  model,
                  context,
                  options,
                  target,
                }: (arrow [model context options] [
                  (const target (call (dot wire "get") [(dot model "id")]))
                  (if' (infix [target "===" undefined]) (throw' (new Error [(tpl ["crest: " (sub provider) " has no model " (sub (dot model "id"))])])))
                  (return (call streamSimple [
                    target
                    context
                    (obj [(spread options) (prop "apiKey" (call credential [provider (dot target "id")])) (prop "fetch" (call routed [provider (dot target "id")]))])
                  ]))
                ])))
              ]))
            ])
          ])))
          (const adopt (async ({
            _event,
            ctx,
            grown,
            current,
            next,
          }: (arrow (typed [(typed _event unknown) (typed ctx ExtensionContext)] (generic Promise [void])) [
            (const grown (new (generic Set [string]) []))
            ({
              model,
              wire,
            }: (forOf model (call (dot ctx "models.list") []) [
              (const wire (call (dot WIRES "get") [(dot model "provider")]))
              (if' (infix [wire "===" undefined "||" (dot model "api") "===" (tpl ["crest-" (sub (dot model "provider"))])]) continue)
              (call (dot wire "set") [(dot model "id") model])
              (if' (call (dot Object "hasOwn") [CHAT_KINDS (infix [(dot model "kind") "??" (str "chat")])]) (call (dot grown "add") [(dot model "provider")]))
            ]))
            ({provider}: (forOf provider grown [
              (call route [provider])
            ]))
            (const current (call (dot ctx "models.current") []))
            (if' (infix [current "===" undefined "||" (not (call (dot WIRES "has") [(dot current "provider")])) "||" (dot current "api") "===" (tpl ["crest-" (sub (dot current "provider"))])]) return')
            (const next (call (dot ctx "models.resolve") [(tpl [(sub (dot current "provider")) "/" (sub (dot current "id"))])]))
            (if' (infix [next "!==" undefined "&&" (dot next "api") "!==" (dot current "api")]) (await (call (dot pi "setModel") [next])))
          ]))))
          (call (dot pi "on") [(str "session_start") adopt])
          (call (dot pi "on") [(str "before_agent_start") adopt])
        ])))))
      ]))
      generators.ts));
    "ablit-system.ts" = ./ablit-system.ts;
    optchat = ./optchat;
  };
  ompSecret = pkgs.writeShellScriptBin "secret" ''
    PATH=${lib.makeBinPath [pkgs.age]}:$PATH exec ${pkgs.bun}/bin/bun ${secrets}/omp-secret.ts "$@"
  '';
  goldfishAudit = pkgs.writeShellScriptBin "goldfish-audit" ''
    OMP_HELPER_BIN="''${OMP_HELPER_BIN:-${omp}/bin/omp}" PATH="''${PATH:+$PATH:}${lib.makeBinPath [pkgs.git]}" exec ${pkgs.bun}/bin/bun ${./goldfish}/goldfish-audit.ts "$@"
  '';
  ompPython = pkgs.python3.withPackages (ps: [ps.pillow ps.numpy ps.pandas ps.fonttools]);
  catalogDefault = "${catalog.defaultProvider}/${catalog.defaultModel}";
  extraFallbacks = config.user.dev.omp.primaryFallbacks;
  hostPrimary =
    if config.user.dev.omp.primaryModel != null
    then {
      model = config.user.dev.omp.primaryModel;
      fallbacks = [catalogDefault] ++ lib.remove catalogDefault catalog.fallbackChains.default;
    }
    else {
      model = catalogDefault;
      fallbacks = catalog.fallbackChains.default;
    };
in {
  options.user.dev.omp = {
    primaryModel = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Host-only primary model override for y0usaf's interactive desktop OMP; host and boxed bots keep the shared catalog default.";
    };
    agyAccounts = lib.mkOption {
      type = lib.types.addCheck (lib.types.listOf (lib.types.enum ["agy1"])) (accounts: lib.length accounts <= 1);
      default = [];
      description = "The single auth-router antigravity-acp login for bots and interactive sessions. Quota or suspension never selects another Google account.";
    };
    agyWorkDirs = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "When a bot's own working dir fails agy-guard's workspace check, run its agy turns in an empty git repo at ~/.local/share/omp/antigravity-acp/work/<bot> instead of sending them to the next model.";
    };
    agyBots = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule ({name, ...}: {
        options = {
          dirs = lib.mkOption {
            type = lib.types.attrsOf (lib.types.strMatching "[A-Za-z0-9_-]+");
            default = {};
            apply = dirs: lib.genAttrs config.user.dev.omp.agyAccounts (account: "${account}-${lib.toLower name}") // dirs;
            description = "The bot's own agy --gemini-dir per account, under ~/.local/share/omp/antigravity-acp; unset accounts get <account>-<bot>.";
          };
          identity = lib.mkOption {
            type = lib.types.str;
            description = "Who the bot is: the head of its dirs' GEMINI.md.";
          };
          rules = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = config.user.dev.ompBot.context.${name} or [];
            description = "The bot's operating rules, after its identity in its dirs' GEMINI.md: by default exactly the text omp gives the bot today outside its tool prompts (user.dev.ompBot.context).";
          };
        };
      }));
      default = {};
      description = "Bots with agy dirs, one per agyAccounts entry, each holding the bot's GEMINI.md (identity and rules); each defaults to agy/gemini-4-neon.";
    };
    agyPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "The guarded agy wrapper, when this host has agy.";
    };
    primaryFallbacks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Host-only fallbacks prepended to retry.fallbackChains.default ahead of the shared catalog chain.";
    };
  };

  config = {
    user.persist.directories = [
      ".omp"
      ".local/share/omp"
      ".local/state/omp-secrets"
      ".gemini"
    ];

    environment.systemPackages = [
      pkgs.jq
      pkgs.age
      pkgs.poppler-utils
      pkgs.sqlite
      ompSecret
      goldfishAudit
    ];

    user.files =
      lib.mapAttrs' (name: source: lib.nameValuePair ".omp/agent/ext/${name}" {source = "${source}";}) extLinks
      // lib.listToAttrs (lib.concatLists (lib.mapAttrsToList (name: bot: map (dir: lib.nameValuePair ".local/share/omp/antigravity-acp/${dir}/GEMINI.md" {source = import ./_agy-identity.nix {inherit pkgs;} name bot;}) (lib.attrValues bot.dirs)) config.user.dev.omp.agyBots))
      // {
        ".omp/agent/config.yml" = {
          generator = lib.generators.toYAML {};
          value = {
            defaultThinkingLevel = catalog.ompThinkingLevel;
            disabledProviders = lib.subtractLists (map (lib.flip lib.pipe [(lib.splitString "/") lib.head]) ([hostPrimary.model] ++ extraFallbacks ++ lib.optional (config.user.dev.omp.agyBots != {}) "agy/gemini-4-neon")) ["ollama" "lm-studio" "llama.cpp" "cursor" "antigravity-cli" "google-ai-ultra" "agy"];
            power.sleepPrevention = "off";
            advisor.enabled = true;
            advisor.reviewMode = "agent-end";
            advisor.continueSeverity = "blocker";
            bash.gitGuard = false;
            startup.checkUpdate = false;
            startup.setupWizard = false;
            startup.quiet = true;
            display.hideToolActivity = true;
            setupVersion = 3;
            dev.autoqa = false;
            debug.enabled = false;
            exa.enabled = false;
            hideThinkingBlock = true;
            inlineToolDescriptors = "off";
            tools.commands = false;
            mcp.evalNamespaces = true;
            recap.enabled = false;
            plan.enabled = false;
            lsp.enabled = false;
            todo.enabled = false;
            astEdit.enabled = false;
            task = {
              maxConcurrency = 0;
              maxRecursionDepth = -1;
              workerThreads = 8;
              isolation.enabled = true;
              autoParallel = "off";
              disabledAgents = ["scout" "reviewer" "security-reviewer" "sonic" "designer" "librarian" "seance"];
              eager = "off";
              completionProbe = false;
              softRequestBudget = 0;
              perCallModel = "on";
            };
            eval = {
              autoBackground = {
                enabled = true;
                thresholdMs = 120000;
              };
              js = false;
            };
            python.interpreter = "${ompPython}/bin/python3";
            codexResets = {
              autoRedeem5h = "no";
              autoRedeemWeekly = "no";
            };
            modelRoles =
              {
                default = hostPrimary.model;
                advisor = catalog.advisorModel;
                judge = catalog.judgeModel;
                task = catalog.taskModel;
                tiny = catalog.tinyModel;
              }
              // lib.optionalAttrs config.hardware.nvidia.enable {
                local = "${ablit.qwen4.provider}/${ablit.qwen4.id}";
              };
            retry.fallbackChains =
              catalog.fallbackChains
              // {
                default = extraFallbacks ++ hostPrimary.fallbacks;
              }
              // {
                "agy/gemini-4-neon" = [catalogDefault] ++ lib.remove catalogDefault catalog.fallbackChains.default;
              };
            retry.fallbackOn = "usage-limit";
            compaction.modelThresholds = {
              "anthropic/claude-opus-5-5" = "f300000";
              "agy/*" = "f2000000000";
            };
            tier = {
              openai = "none";
              anthropic = "none";
              google = "none";
              devin = "none";
              subagent = "none";
              advisor = "none";
            };
            extensions = map (path: "${extDir}/${path}") [
              "agy.ts"
              "pi-chronobreak"
              "pi-donsetch"
              "msg-timestamps.ts"
              "message-interrupts.ts"
              "box-commands.ts"
              "cwd.ts"
              "secrets/secrets.ts"
              "crest-auth.ts"
              "crest-reroute.ts"
              "subq.ts"
              "optchat/extension.ts"
              "board.ts"
              "ablit-system.ts"
              "tools.ts"
            ];
          };
        };
        ".omp/agent/SYSTEM_TEMPLATE.md".text = "{% if mountedCommands %}{{toolCommandDocs}}{% endif %}\n";
        ".omp/agent/keybindings.yml" = {
          generator = lib.generators.toYAML {};
          value = {
            "app.live.toggle" = [];
            "app.plan.toggle" = [];
          };
        };
        ".omp/agent/models.yml".text =
          builtins.readFile ./models.yml
          + lib.optionalString config.hardware.nvidia.enable "\n  ${ablit.qwen4.provider}: ${builtins.toJSON {
            baseUrl = "http://127.0.0.1:${toString ablit.qwen4.port}/v1";
            apiKey = "!echo unused";
            models = [
              {
                api = "openai-completions";
                inherit (ablit.qwen4) id name contextWindow maxTokens;
                reasoning = true;
                input = ["text"];
              }
            ];
          }}\n";
      };
  };
}
