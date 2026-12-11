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
  user = config.user.name;
  home = config.users.users.${user}.home;
  catalog = config.user.dev.modelCatalog;
  catalogDefault = "${catalog.defaultProvider}/${catalog.defaultModel}";
  primaryModel = catalogDefault;
  primaryFallbacks = [catalogDefault] ++ lib.remove catalogDefault catalog.fallbackChains.default;
  authRouterPort = 9411;
  prompts = config.user.dev.ompPrompts;
  ompPython = pkgs.python3.withPackages (ps: [ps.pillow ps.numpy ps.pandas ps.fonttools]);
  shares = [];
  inherit (config.user.dev.omp) agyAccounts;
  agyBots = lib.filter (bot: config.user.dev.omp.agyBots ? ${bot.name}) (map (bot: bot // {agy = config.user.dev.omp.agyBots.${bot.name} or {};}) bots);
  agyOn = config.user.dev.omp.agyBots != {};
  bots = [
    {
      name = "CU-Bot";
      user = "cubot";
      uid = 2001;
      folders = ["cu-workbench"];
    }
    {
      name = "baobot";
      user = "baobot";
      uid = 2002;
      folders = [];
    }
    {
      name = "Regal";
      user = "regal";
      uid = 2003;
      folders = [];
    }
    {
      name = "Sweep";
      user = "sweepbot";
      uid = 2004;
      folders = ["sweep-workbench"];
    }
    {
      name = "Dash";
      user = "dashbot";
      uid = 2005;
      folders = ["dash-workbench"];
    }
    {
      name = "Mint";
      user = "mintbot";
      uid = 2006;
      folders = [];
    }
    {
      name = "CU-Security-Bot";
      user = "cusecbot";
      uid = 2007;
      folders = ["cu-workbench"];
    }
  ];
  loginPaths = [
    ".npmrc"
    ".config/agent-slack/credentials.json"
    ".config/gws"
    ".local/share/com.vercel.cli/profiles/work"
    ".supabase/access-token"
  ];
  browsers = {
    Sweep = {
      profile = "${home}/.local/state/omp-bot/bots/Sweep/browser";
      port = 9223;
    };
    baobot = {
      profile = "${home}/.local/state/baobot/chromium";
      port = 9222;
    };
  };
  hostAddress = "10.0.2.2";
  hostAddresses = "10.0.2.0/24";
  guestAddress = "10.0.2.15";
  dnsAddress = "10.0.2.3";
  gatewayPort = 8899;
  boxUid = option: name:
    (lib.findFirst (bot: bot.name == name) (throw "user.dev.${option} names ${name}, which is not a bot in the box") bots).uid;
  grants =
    (lib.mapAttrsToList (name: browser: {
        address = "127.0.0.1";
        ports = [browser.port];
        inherit (lib.findFirst (bot: bot.name == name) {uid = 1001;} bots) uid;
      })
      browsers)
    ++ (lib.mapAttrsToList (name: host: {
        address = hostAddresses;
        inherit (host) ports;
        uid = boxUid "ompBoxHostCdp" name;
      })
      config.user.dev.ompBoxHostCdp)
    ++ (lib.mapAttrsToList (name: host: {
        address = hostAddresses;
        inherit (host) ports;
        uid = boxUid "ompBoxHostServices" name;
      })
      config.user.dev.ompBoxHostServices);
  browserCdpGuard = lib.concatStrings (lib.mapAttrsToList (_: holders: let
      inherit (lib.head holders) address port;
    in ''
      ip daddr ${address} tcp dport ${toString port} meta skuid { ${lib.concatStringsSep ", " (lib.unique (map (g: toString g.uid) holders))} } accept
      ip daddr ${address} tcp dport ${toString port} reject with tcp reset
    '')
    (lib.groupBy (g: "${g.address} ${toString g.port}")
      (lib.concatMap (g:
          map (port: {
            inherit (g) address uid;
            inherit port;
          })
          g.ports)
        grants)));
  privateAddresses = [
    "10.0.0.0/8"
    "100.64.0.0/10"
    "169.254.0.0/16"
    "172.16.0.0/12"
    "192.168.0.0/16"
  ];
  privateAddressSet = "{ ${lib.concatStringsSep ", " privateAddresses} }";
  slirpHost6 = "fec0::2";
  hostGuard = lib.concatStringsSep "\n" [
    "ip daddr ${dnsAddress} udp dport 53 accept"
    "ip daddr ${dnsAddress} tcp dport 53 accept"
    "ip daddr ${hostAddress} tcp dport ${toString gatewayPort} accept"
    "ip daddr ${hostAddress} tcp dport ${toString ablit.port} accept"
    "ip daddr ${hostAddress} tcp dport ${toString ablit.inkling.port} accept"
    browserCdpGuard
    "ip daddr ${privateAddressSet} ip daddr != ${guestAddress} ct state new meta l4proto tcp reject with tcp reset"
    "ip daddr ${privateAddressSet} ip daddr != ${guestAddress} ct state new reject"
    "ip6 daddr ${slirpHost6} ct state new meta l4proto tcp reject with tcp reset"
    "ip6 daddr ${slirpHost6} ct state new reject"
    "ip6 daddr fc00::/7 ct state new meta l4proto tcp reject with tcp reset"
    "ip6 daddr fc00::/7 ct state new reject"
  ];
  json = lib.generators.toJSON {};

  proxy = pkgs.writers.writePython3Bin "omp-gateway-proxy" {} (generators.python.render (({
      AttributeError,
      Exception,
      IndexError,
      None,
      ValueError,
      any,
      as,
      assign,
      async,
      augAssign,
      await,
      blank,
      break,
      bytearray,
      bytes,
      bytes',
      call,
      class,
      commas,
      compFor,
      compIf,
      continue,
      def,
      dict,
      dot,
      except,
      field,
      finally,
      for,
      gen,
      hang,
      if',
      ifElse,
      import',
      index,
      int,
      isinstance,
      kw,
      len,
      list,
      listComp,
      neg,
      not,
      pair,
      pass,
      raise,
      return,
      rows,
      set,
      setComp,
      slice,
      sq,
      star,
      str,
      str',
      strings,
      ternary,
      try,
      tuple,
      walrus,
      while,
      with',
      ...
    }: ({
      asyncio,
      base64,
      json,
      os,
      ssl,
      sys,
      GATEWAY,
      CREST_AUTH,
      HOST,
      PORT,
      CREST,
      ONLY,
      ONLY_HOST,
      ACCOUNT,
      RESIDENCY,
      DROP,
      CrestError,
      header_name,
      model_of,
      crest_auth,
      crest_token,
      hint,
      spent,
      limited,
      residency,
      credentials,
      route,
      read_body,
      exchange,
      pump,
      relay,
      failure,
      handle,
      main,
    }: [
      (import' asyncio)
      (import' base64)
      (import' json)
      (import' os)
      (import' ssl)
      (import' sys)
      blank
      (assign GATEWAY (str "ai-gateway.vercel.sh"))
      (assign CREST_AUTH (index (dot os "environ") (str "CREST_AUTH")))
      (assign HOST (call (dot os "environ.get") [(str "HOST") (str "127.0.0.1")]))
      (assign PORT (call int [(call (dot os "environ.get") [(str "PORT") (str "8899")])]))
      (assign ONLY (call (dot os "environ.get") [(str "CREST_ONLY") (str "")]))
      (assign ONLY_HOST (call (dot os "environ.get") [(str "CREST_HOST") (str "")]))
      (assign CREST (dict (rows [(pair (str "anthropic") (tuple [(str "api.anthropic.com") (str "")])) (pair (str "openai-codex") (tuple [(str "chatgpt.com") (str "/backend-api")]))])))
      (assign ACCOUNT (str "chatgpt-account-id"))
      (assign RESIDENCY (str "x-openai-internal-codex-residency"))
      (assign DROP (set (rows [(str "host") (str "authorization") (str "x-api-key") (str "cf-aig-authorization") (str "connection") (str "proxy-connection") (str "accept-encoding")])))
      blank
      blank
      (class CrestError [Exception] [
        pass
      ])
      blank
      blank
      (def header_name ({raw'}: {
        params = [raw'];
        body = [
          (return (call (dot (call (dot (index (call (dot raw' "partition") [(str ":")]) 0) "strip") []) "lower") []))
        ];
      }))
      blank
      blank
      (async (def crest_auth ({
        args,
        process,
        out,
        err,
        detail,
      }: {
        params = [(star args)];
        body = [
          (assign process (await (call (dot asyncio "create_subprocess_exec") (rows [CREST_AUTH (str "json") (star args) (kw "stdout" (dot asyncio "subprocess.PIPE")) (kw "stderr" (dot asyncio "subprocess.PIPE"))]))))
          (assign (commas [out err]) (await (call (dot process "communicate") [])))
          (if' [(dot process "returncode") "!=" 0] [
            (assign detail [(call (dot (call (dot err "decode") []) "strip") []) "or" (str ["exit " (field (dot process "returncode"))])])
            (raise (call CrestError [(str ["crest-auth json " (field (call (dot (sq " ") "join") [args])) ": " (field detail)])]))
          ])
          (return out)
        ];
      })))
      blank
      blank
      (async (def crest_token ({
        provider,
        model,
      }: {
        params = [provider model];
        body = [
          (return (call (dot json "loads") [(await (call crest_auth [(str "token") provider model]))]))
        ];
      })))
      blank
      blank
      (def model_of ({data}: {
        params = [data];
        body = [
          (try [
              (return (call str' [(call (dot (call (dot json "loads") [data]) "get") [(str "model") (str "")])]))
            ] [
              (except (tuple [AttributeError ValueError]) [
                (return (str ""))
              ])
            ])
        ];
      }))
      blank
      blank
      (def hint ({raw'}: {
        params = [raw'];
        body = [
          (return (str [(field (call header_name [raw'])) "=" (field (call (dot (index (call (dot raw' "partition") [(sq ":")]) 2) "strip") []))]))
        ];
      }))
      blank
      blank
      (async (def spent ({
        token,
        model,
        code,
        head,
        body,
        lines,
        cool_args,
        marker,
        chunked,
        raw',
        name,
        plain,
        pos,
        end,
        stop,
        size,
        out,
        answer,
        verdict,
      }: {
        params = [token model code head body];
        body = [
          (if' [(call int [code]) "<" 400] [
            (return false)
          ])
          (assign lines (index (call (dot (call (dot head "decode") [(str "latin1")]) "split") [(str "\\r\\n")]) (slice 1 null)))
          (assign cool_args (list (rows [(str "cool") (index token (str "login")) model code (star (listComp ({raw'}: [(call hint [raw']) (compFor raw' lines) (compIf raw')])))])))
          (assign marker (bytes (str "oauth_not_allowed_for_organization")))
          (if' [code "==" (str "403") "and" body] [
            (assign plain body)
            (assign chunked false)
            (for raw' lines [
              (assign name (call header_name [raw']))
              (if' [name "==" (str "transfer-encoding") "and" (str "chunked") "in" (call (dot raw' "lower") [])] [
                (assign chunked true)
              ])
            ])
            (if' chunked [
              (assign out (call bytearray []))
              (assign pos 0)
              (while true [
                (assign end (call (dot body "find") [(bytes (str "\\r\\n")) pos]))
                (if' [end "<" 0] [
                  break
                ])
                (assign size (call int [[(call (dot (index (call (dot (index body (slice pos end)) "split") [(bytes (str ";"))]) 0) "strip") []) "or" (bytes (str "0"))] 16]))
                (if' [size "==" 0] [
                  break
                ])
                (assign pos [end "+" 2])
                (assign stop [pos "+" size])
                (augAssign out "+=" (index body (slice pos stop)))
                (assign pos [stop "+" 2])
              ])
              (assign plain (call bytes' [out]))
            ])
            (if' [marker "in" plain] [
              (call (dot cool_args "extend") [(list (rows [(str "--body") (call (dot plain "decode") [(str "utf-8") (str "replace")])]))])
            ])
          ])
          (assign answer (await (call crest_auth [(star cool_args)])))
          (assign verdict (call (dot json "loads") [answer]))
          (return [(call (dot verdict "get") [(str "retry")]) "or" (call (dot verdict "get") [(str "limited")])])
        ];
      })))
      blank
      blank
      (def limited ({
        token,
        error,
        body,
      }: {
        params = [token];
        body = [
          (assign error (dict (rows [(pair (str "type") (str "rate_limit_error")) (pair (str "code") (str "usage_limit_reached")) (pair (str "message") (index token (str "error")))])))
          (assign body (call (dot json "dumps") [(dict [(pair (str "type") (str "error")) (pair (str "error") error)])]))
          (if' ONLY [
            (assign body (call (dot json "dumps") [(dict (rows [(pair (str "code") (str "resource_exhausted")) (pair (str "message") (index token (str "error")))]))]))
          ])
          (assign body (call (dot body "encode") []))
          (return [(call (dot (hang (strings (rows [(str "HTTP/1.1 429 Too Many Requests\\r\\n") (str "Content-Type: application/json\\r\\n") (str ["Retry-After: " (field (index token (sq "retry"))) "\\r\\n"]) (str ["Content-Length: " (field (call len [body])) "\\r\\nConnection: close\\r\\n\\r\\n"])]))) "encode") []) "+" body])
        ];
      }))
      blank
      blank
      (def residency ({
        access,
        segment,
        claims,
        auth,
        claim,
        value,
      }: {
        params = [access];
        body = [
          (try [
              (assign segment (index (call (dot access "split") [(str ".")]) 1))
              (assign claims (call (dot json "loads") (rows [(call (dot base64 "urlsafe_b64decode") [[segment "+" (str "=") "*" [(neg (call len [segment])) "%" 4]]])])))
            ] [
              (except (tuple [IndexError ValueError]) [
                (return None)
              ])
            ])
          (assign auth (call (dot claims "get") [(str "https://api.openai.com/auth") (dict [])]))
          (for claim (tuple [(str "chatgpt_data_residency") (str "chatgpt_compute_residency")]) [
            (assign value (call (dot auth "get") [claim]))
            (if' [(call isinstance [value str']) "and" (call (dot value "strip") [])] [
              (return (call (dot value "strip") []))
            ])
          ])
          (return None)
        ];
      }))
      blank
      blank
      (def credentials ({
        provider,
        token,
        names,
        lines,
        secret,
        place,
      }: {
        params = [provider token names];
        body = [
          (assign secret [(call (dot token "get") [(str "access")]) "or" (index token (str "key"))])
          (assign lines (list [(str ["Authorization: Bearer " (field secret)])]))
          (if' [provider "==" (str "openai-codex")] [
            (if' [ACCOUNT "not in" names "and" (call (dot token "get") [(str "account_id")])] [
              (call (dot lines "append") [(str [(field ACCOUNT) ": " (field (index token (sq "account_id")))])])
            ])
            (assign place (call residency [(index token (str "access"))]))
            (if' [RESIDENCY "not in" names "and" place] [
              (call (dot lines "append") [(str [(field RESIDENCY) ": " (field place)])])
            ])
          ])
          (return lines)
        ];
      }))
      blank
      blank
      (def route ({
        path,
        provider,
        host,
        prefix,
        mount,
      }: {
        params = [path];
        body = [
          (if' ONLY [
            (return (commas [ONLY ONLY_HOST path]))
          ])
          (for (commas [provider (tuple [host prefix])]) (call (dot CREST "items") []) [
            (assign mount (str ["/" (field provider)]))
            (if' [path "==" mount "or" (call (dot path "startswith") [(tuple [(str [(field mount) "/"]) (str [(field mount) "?"])])])] [
              (return (commas [provider host [prefix "+" (call (dot path "removeprefix") [mount])]]))
            ])
          ])
          (return (commas [(str "vercel-ai-gateway") GATEWAY path]))
        ];
      }))
      blank
      blank
      (async (def read_body ({
        reader,
        headers,
        length,
        chunked,
        raw',
        name,
        value,
        data,
        line,
        size,
      }: {
        params = [reader headers];
        body = [
          (assign length 0)
          (assign chunked false)
          (for raw' headers [
            (assign name (call header_name [raw']))
            (assign value (call (dot (index (call (dot raw' "partition") [(str ":")]) 2) "strip") []))
            (ifElse [name "==" (str "content-length")] [
                (assign length (call int [value]))
              ] (if' [name "==" (str "transfer-encoding") "and" (str "chunked") "in" (call (dot value "lower") [])] [
                (assign chunked true)
              ]))
          ])
          (if' (not chunked) [
            (return (ternary (await (call (dot reader "readexactly") [length])) length (bytes (str ""))))
          ])
          (assign data (call bytearray []))
          (while true [
            (assign line (await (call (dot reader "readline") [])))
            (augAssign data "+=" line)
            (assign size (call int [[(call (dot (index (call (dot line "split") [(bytes (str ";"))]) 0) "strip") []) "or" (bytes (str "0"))] 16]))
            (if' [size "==" 0] [
              (augAssign data "+=" (await (call (dot reader "readline") [])))
              (return (call bytes' [data]))
            ])
            (augAssign data "+=" (await (call (dot reader "readexactly") [[size "+" 2]])))
          ])
        ];
      })))
      blank
      blank
      (async (def exchange ({
        host,
        request,
        context,
        reader,
        writer,
        head,
      }: {
        params = [host request];
        body = [
          (assign context (call (dot ssl "create_default_context") []))
          (assign (commas [reader writer]) (await (call (dot asyncio "open_connection") (rows [[host 443 (kw "ssl" context) (kw "server_hostname" host)]]))))
          (call (dot writer "write") [request])
          (await (call (dot writer "drain") []))
          (assign head (await (call (dot reader "readuntil") [(bytes (str "\\r\\n\\r\\n"))])))
          (return (commas [reader writer head]))
        ];
      })))
      blank
      blank
      (async (def pump ({
        source,
        sink,
        data,
      }: {
        params = [source sink];
        body = [
          (while (walrus data (await (call (dot source "read") [65536]))) [
            (call (dot sink "write") [data])
            (await (call (dot sink "drain") []))
          ])
        ];
      })))
      blank
      blank
      (async (def relay ({
        client_reader,
        client_writer,
        up_reader,
        up_writer,
        both,
        tasks,
        done,
        pending,
        task,
      }: {
        params = [client_reader client_writer up_reader up_writer both];
        body = [
          (assign tasks (list [(call (dot asyncio "create_task") [(call pump [up_reader client_writer])])]))
          (if' both [
            (call (dot tasks "append") [(call (dot asyncio "create_task") [(call pump [client_reader up_writer])])])
          ])
          (assign (commas [done pending]) (await (call (dot asyncio "wait") (rows [[tasks (kw "return_when" (dot asyncio "FIRST_COMPLETED"))]]))))
          (for task pending [
            (call (dot task "cancel") [])
          ])
          (for task done [
            (call (dot task "exception") [])
          ])
        ];
      })))
      blank
      blank
      (def failure ({
        status,
        message,
        body,
      }: {
        params = [status message];
        body = [
          (assign body (call (dot message "encode") []))
          (return [(call (dot (hang (strings (rows [(str ["HTTP/1.1 " (field status) "\\r\\nContent-Type: text/plain\\r\\n"]) (str ["Content-Length: " (field (call len [body])) "\\r\\nConnection: close\\r\\n\\r\\n"])]))) "encode") []) "+" body])
        ];
      }))
      blank
      blank
      (async (def handle ({
        reader,
        writer,
        head,
        method,
        path,
        _,
        lines,
        upgrade,
        kept,
        names,
        provider,
        host,
        target,
        upstream,
        answered,
        body,
        token,
        outgoing,
        up_reader,
        response,
        resp_lines,
        err_body,
        framed,
        raw',
        hn,
        model,
        code,
        note,
        error,
      }: {
        params = [reader writer];
        body = [
          (try [
              (assign head (await (call (dot reader "readuntil") [(bytes (str "\\r\\n\\r\\n"))])))
              (assign (commas [method path _]) (call (dot (index (call (dot (call (dot head "decode") [(str "latin1")]) "split") [(str "\\r\\n")]) 0) "split") [(str " ") 2]))
            ] [
              (except Exception [
                (call (dot writer "close") [])
                (return null)
              ])
            ])
          (assign lines (listComp ({raw'}: [raw' (compFor raw' (index (call (dot (call (dot head "decode") [(str "latin1")]) "split") [(str "\\r\\n")]) (slice 1 null))) (compIf raw')])))
          (assign upgrade (call any [(gen ({raw'}: [[(call header_name [raw']) "==" (str "upgrade")] (compFor raw' lines)]))]))
          (assign kept (listComp ({raw'}: [raw' (compFor raw' lines) (compIf [(call header_name [raw']) "not in" DROP])])))
          (assign names (setComp ({raw'}: [(call header_name [raw']) (compFor raw' kept)])))
          (assign (commas [provider host target]) (call route [path]))
          (assign upstream None)
          (assign answered false)
          (try [
              (assign body (await (call read_body [reader kept])))
              (assign model (call model_of [body]))
              (while true [
                (assign token (await (call crest_token [provider model])))
                (if' [(str "error") "in" token] [
                  (assign answered true)
                  (call (dot writer "write") [(call limited [token])])
                  break
                ])
                (assign outgoing (list (rows [(str [(field method) " " (field target) " HTTP/1.1"]) (str ["Host: " (field host)]) (star (call credentials [provider token names])) (star kept) (ternary (str "Connection: Upgrade") upgrade (str "Connection: close")) (str "") (str "")])))
                (assign (commas [up_reader upstream response]) (await (call exchange (rows [[host [(call (dot (call (dot (str "\\r\\n") "join") [outgoing]) "encode") [(str "latin1")]) "+" body]]]))))
                (assign code (call (dot (index (call (dot response "split") [(bytes (str " ")) 2]) 1) "decode") []))
                (assign note (str [(field provider) " " (field (index token (sq "login"))) " " (field code) "\\n"]))
                (call (dot sys "stderr.write") [note])
                (call (dot sys "stderr.flush") [])
                (assign err_body None)
                (if' [(not upgrade) "and" code "==" (str "403")] [
                  (assign resp_lines (index (call (dot (call (dot response "decode") [(str "latin1")]) "split") [(str "\\r\\n")]) (slice 1 null)))
                  (assign resp_lines (listComp ({raw'}: [raw' (compFor raw' resp_lines) (compIf raw')])))
                  (assign framed false)
                  (for raw' resp_lines [
                    (assign hn (call header_name [raw']))
                    (if' [hn "==" (str "content-length")] [
                      (assign framed true)
                    ])
                    (if' [hn "==" (str "transfer-encoding") "and" (str "chunked") "in" (call (dot raw' "lower") [])] [
                      (assign framed true)
                    ])
                  ])
                  (ifElse framed [
                      (assign err_body (await (call read_body [up_reader resp_lines])))
                    ] [
                      (assign err_body (await (call (dot up_reader "read") [])))
                    ])
                ])
                (if' [(not upgrade) "and" (await (call spent (rows [token model code response err_body])))] [
                  (call (dot upstream "close") [])
                  continue
                ])
                (assign answered true)
                (call (dot writer "write") [response])
                (if' [err_body "is not" None] [
                  (call (dot writer "write") [err_body])
                  (await (call (dot writer "drain") []))
                  break
                ])
                (await (call (dot writer "drain") []))
                (await (call relay [reader writer up_reader upstream upgrade]))
                break
              ])
            ] [
              (except (as CrestError error) [
                (if' (not answered) [
                  (call (dot writer "write") [(call failure [(str "502 Bad Gateway") (call str' [error])])])
                ])
              ])
              (except (as Exception error) [
                (if' (not answered) [
                  (call (dot writer "write") (rows [(call failure [(str "502 Bad Gateway") (str ["upstream failed: " (field error)])])]))
                ])
              ])
              (finally [
                (if' upstream [
                  (call (dot upstream "close") [])
                ])
                (try [
                    (await (call (dot writer "drain") []))
                  ] [
                    (except Exception [
                      pass
                    ])
                  ])
                (call (dot writer "close") [])
              ])
            ])
        ];
      })))
      blank
      blank
      (async (def main ({server}: {
        params = [];
        body = [
          (assign server (await (call (dot asyncio "start_server") [handle HOST PORT])))
          (async (with' [server] [
            (await (call (dot server "serve_forever") []))
          ]))
        ];
      })))
      blank
      blank
      (call (dot asyncio "run") [(call main [])])
    ]))
    generators.python));
  gatewayUrl = "http://${hostAddress}:${toString gatewayPort}";
  historySnapshot = pkgs.writers.writePython3 "omp-history-snapshot" {} ''
    import sqlite3
    import sys


    def dated(source, out):
        try:
            uri = "file:" + source + "?mode=ro"
            # A profile that holds the database to itself answers nothing:
            # three seconds fits a copy that can happen and a quick start.
            live = sqlite3.connect(uri, uri=True, timeout=3)
            live.execute("VACUUM INTO ?", (out,))
            live.close()
        except sqlite3.Error as error:
            print("cannot copy " + source + ": " + str(error), file=sys.stderr)
            return 0
        copy = sqlite3.connect(out)
        if copy.execute("PRAGMA quick_check").fetchone()[0] != "ok":
            print("copy of " + source + " fails its check", file=sys.stderr)
            copy.close()
            return 0
        # A rollback journal is what lets the root-owned, read-only
        # snapshot open for the bot at all.
        copy.execute("PRAGMA journal_mode=DELETE")
        rows = copy.execute(
            "select count(last_visit_date) from moz_places"
        ).fetchone()[0]
        copy.close()
        return rows


    print(dated(sys.argv[1], sys.argv[2]))
  '';
  seedMount = "/mnt/seed";
  extensions = {
    "ablit-system.ts" = "${./ablit-system.ts}";
    "crest-reroute.ts" = "${./crest-reroute.ts}";
    "heartbeat.ts" = "${./heartbeat.ts}";
    optchat = "${./optchat}";
    secrets = "${./secrets}";
    pi-donsetch = "${inputPackages.pi-donsetch.default}";
    board = builtins.dirOf config.user.dev.ompBoard.extension;
    "tools.ts" = "${./tools.ts}";
    "agy.ts" = "${./agy/extension.ts}";
  };
  inBox = name: "${seedMount}/current/ext/${name}";
  mkAblitBin = {
    name,
    modelSpec,
  }:
    pkgs.writeScript name ''
      #!/bin/sh
      set -eu
      seed=${seedMount}/current
      state=$(mktemp -d "$HOME/.${name}.XXXXXX")
      chmod 700 "$state"
      cleanup() {
        status=$?
        trap - EXIT HUP INT TERM
        rm -rf "$state"
        exit "$status"
      }
      trap cleanup EXIT
      trap 'exit 129' HUP
      trap 'exit 130' INT
      trap 'exit 143' TERM
      mkdir -p "$state/agent" "$state/data" "$state/state" "$state/cache" "$state/tmp" "$state/work"
      cp "$seed/models.json" "$seed/settings.json" "$seed/models.yml" "$seed/keybindings.yml" "$state/agent/"
      cp "$seed/ablit.yml" "$state/agent/config.yml"
      prompt=""
      if [ "''${1:-}" = "--ablit-system-prompt" ] && [ "$#" -ge 2 ]; then
        prompt=$2
        shift 2
      fi
      cd "$state/work"
      PI_CONFIG_DIR="''${state#"$HOME"/}"         XDG_DATA_HOME="$state/data"         XDG_STATE_HOME="$state/state"         XDG_CACHE_HOME="$state/cache"         TMPDIR="$state/tmp"         HISTFILE=/dev/null         OMP_ABLIT_BARE=1         OMP_ABLIT_SYSTEM_PROMPT="$prompt"         ${inputPackages.oh-my-pi.omp}/bin/omp         --no-session         --tools ""         --no-extensions         --no-skills         --no-rules         --no-context-files         --no-title         --no-lsp         --offline         -e "$seed/ext/ablit-system.ts"         --system-prompt "$prompt"         --model ${modelSpec}         --config "$seed/ablit.yml"         "$@"
    '';
  seedBin = {
    omp = pkgs.writeShellScript "omp" ''exec ${inputPackages.oh-my-pi.omp}/bin/omp "$@"'';
    age = "${pkgs.age}/bin/age";
    age-keygen = "${pkgs.age}/bin/age-keygen";
    mint-ctl = "${inputPackages.mint.default}/bin/mint-ctl";
    secret = pkgs.writeScript "secret" ''
      #!/bin/sh
      exec bun "''${0%/*}/../ext/secrets/omp-secret.ts" "$@"
    '';
    omp-ablit = mkAblitBin {
      name = "omp-ablit";
      modelSpec = "ablit/${ablit.id}";
    };
    omp-ablit-gemma = mkAblitBin {
      name = "omp-ablit-gemma";
      modelSpec = "ablit/${ablit.gemma.id}";
    };
    omp-ablit-inkling = mkAblitBin {
      name = "omp-ablit-inkling";
      modelSpec = "ablit-inkling/${ablit.inkling.id}";
    };
  };
  optchatExtension = "${inBox "optchat"}/extension.ts";
  ompExtensions = [
    "${inBox "agy.ts"}"
    "${inBox "ablit-system.ts"}"
    "${inBox "crest-reroute.ts"}"
    "${inBox "heartbeat.ts"}"
    "${inBox "pi-donsetch"}"
    "${inBox "secrets"}/secrets.ts"
    "${inBox "board"}/${builtins.baseNameOf config.user.dev.ompBoard.extension}"
    "${inBox "tools.ts"}"
    optchatExtension
  ];
  files = {
    models = pkgs.writeText "models.json" (json catalog.models);
    modelKeys = pkgs.writeText "models.yml" ''
      providers:
        vercel-ai-gateway:
          baseUrl: ${gatewayUrl}
          apiKey: "!echo unused"
          models:
            - api: openai-completions
              baseUrl: ${gatewayUrl}/v1
              compat:
                vercelGatewayRouting:
                  only:
                    - baseten
                    - deepinfra
                    - fireworks
              contextWindow: 1000000
              cost:
                cacheRead: 0.04
                cacheWrite: 0
                input: 0.2
                output: 0.4
              id: deepseek/deepseek-v4-flash
              input: [text]
              maxTokens: 384000
              name: DeepSeek V4 Flash
              reasoning: true
            - api: openai-completions
              baseUrl: ${gatewayUrl}
              contextWindow: 1048576
              cost:
                cacheRead: 0.1
                cacheWrite: 0
                input: 2
                output: 10
              id: google/gemini-4-argon
              input: [text, image]
              maxTokens: 65536
              name: Gemini 4 Argon
              reasoning: true
            - api: openai-completions
              baseUrl: ${gatewayUrl}
              contextWindow: 1048576
              cost:
                cacheRead: 0.1
                cacheWrite: 0
                input: 2
                output: 10
              id: google/gemini-4-carbon
              input: [text, image]
              maxTokens: 65536
              name: Gemini 4 Carbon
              reasoning: true
            - api: openai-completions
              baseUrl: ${gatewayUrl}
              contextWindow: 1048576
              cost:
                cacheRead: 0.075
                cacheWrite: 0
                input: 1.5
                output: 7.5
              id: google/gemini-4-hydrogen
              input: [text, image]
              maxTokens: 65536
              name: Gemini 4 Hydrogen
              reasoning: true
        anthropic:
          baseUrl: ${gatewayUrl}/anthropic
          apiKey: "!echo sk-ant-oat-crest"
        openai-codex:
          baseUrl: ${gatewayUrl}/openai-codex
          apiKey: "!echo crest"
          models:
            - api: openai-codex-responses
              baseUrl: ${gatewayUrl}/openai-codex
              contextWindow: 272000
              cost:
                cacheRead: 0.4
                cacheWrite: 0
                input: 8
                output: 40
              id: gpt-6.3-astra
              input: [text, image]
              maxTokens: 128000
              name: GPT-6.3 Astra
              reasoning: true
        ablit:
          baseUrl: http://10.0.2.2:${toString ablit.port}/v1
          apiKey: "!echo unused"
          models:
            - api: openai-completions
              id: ${ablit.id}
              name: ${ablit.name}
              reasoning: true
              input: [text]
              contextWindow: ${toString ablit.contextWindow}
              maxTokens: ${toString ablit.maxTokens}
            - api: openai-completions
              id: ${ablit.gemma.id}
              name: ${ablit.gemma.name}
              reasoning: true
              input: [text]
              contextWindow: ${toString ablit.gemma.contextWindow}
              maxTokens: ${toString ablit.gemma.maxTokens}
        ablit-inkling:
          baseUrl: http://10.0.2.2:${toString ablit.inkling.port}/v1
          apiKey: "!echo unused"
          models:
            - api: openai-completions
              id: ${ablit.inkling.id}
              name: ${ablit.inkling.name}
              reasoning: true
              input: [text, image]
              contextWindow: ${toString ablit.inkling.contextWindow}
              maxTokens: ${toString ablit.inkling.maxTokens}
    '';
    ablitConfig = pkgs.writeText "ablit.yml" ''
      setupVersion: 2
      startup:
        setupWizard: false
        checkUpdate: false
        quiet: true
      display:
        hideToolActivity: true
      hideThinkingBlock: true
      recap:
        enabled: false
      advisor:
        enabled: false
      spelling:
        autocomplete: "off"
      composer:
        predictions: false
        predictionAlternatives: false
        recallClearedDrafts: false
      memory:
        backend: "off"
      debug:
        enabled: false
      telemetry:
        otlpExportEnabled: false
      tier:
        openai: none
        anthropic: none
        google: none
        devin: none
        subagent: none
        advisor: none
      extensions: ${builtins.toJSON ["${inBox "ablit-system.ts"}"]}
    '';
    settings = pkgs.writeText "settings.json" (json {
      defaultProvider = lib.head (lib.splitString "/" primaryModel);
      defaultModel = lib.concatStringsSep "/" (lib.tail (lib.splitString "/" primaryModel));
      defaultThinkingLevel = catalog.ompThinkingLevel;
      enabledModels = catalog.enabledModels ++ ["ablit/${ablit.id}" "ablit/${ablit.gemma.id}" "ablit-inkling/${ablit.inkling.id}"];
      packages = [];
    });
    config = pkgs.writeText "config.yml" ''
      setupVersion: 2
      disabledProviders: ${builtins.toJSON (lib.subtractLists ([(lib.head (lib.splitString "/" primaryModel))] ++ lib.optional agyOn "agy") ["ollama" "lm-studio" "llama.cpp" "cursor" "antigravity-cli" "google-ai-ultra" "agy"])}
      startup:
        setupWizard: false
        checkUpdate: false
        quiet: true
      display:
        hideToolActivity: true
      hideThinkingBlock: true
      inlineToolDescriptors: "off"
      tools:
        commands: false
      mcp:
        evalNamespaces: true
      recap:
        enabled: false
      advisor:
        enabled: true
        reviewMode: agent-end
        continueSeverity: blocker
      defaultThinkingLevel: ${catalog.ompThinkingLevel}
      plan:
        enabled: false
      modelRoles:
        advisor: ${catalog.advisorModel}
        default: ${primaryModel}
        judge: ${catalog.judgeModel}
        task: ${catalog.taskModel}
        tiny: ${catalog.tinyModel}
      retry:
        fallbackOn: usage-limit
        fallbackChains: ${builtins.toJSON (catalog.fallbackChains // {default = primaryFallbacks;} // lib.optionalAttrs agyOn {"agy/gemini-4-neon" = primaryFallbacks;})}
      compaction:
        modelThresholds:
          anthropic/claude-opus-5-5: f300000
          "agy/*": f2000000000
      tier:
        openai: none
        anthropic: none
        google: none
        devin: none
        subagent: none
        advisor: none
      eval:
        autoBackground:
          enabled: true
          thresholdMs: 120000
        js: false
      python:
        interpreter: ${ompPython}/bin/python3
      lsp:
        enabled: false
      todo:
        enabled: false
      astEdit:
        enabled: false
      task:
        maxConcurrency: 0
        maxRecursionDepth: -1
        workerThreads: 8
        isolation:
          enabled: true
        autoParallel: "off"
        disabledAgents: [scout, reviewer, security-reviewer, sonic, designer, librarian, seance]
        showResolvedModelBadge: false
        eager: "off"
        enableLsp: false
        completionProbe: false
        softRequestBudget: 0
        perCallModel: "on"
      extensions: ${builtins.toJSON ompExtensions}
    '';
    agentsMd = pkgs.writeText "AGENTS.md" config.user.dev.prompts.agentsMd.portable;
    taskAgent = pkgs.writeText "task.md" prompts.taskAgent;
    systemTemplate = pkgs.writeText "SYSTEM_TEMPLATE.md" "{% if mountedCommands %}{{toolCommandDocs}}{% endif %}\n";
    keybindings = pkgs.writeText "keybindings.yml" (lib.generators.toYAML {} {
      "app.live.toggle" = [];
      "app.plan.toggle" = [];
    });
  };
  seed = pkgs.runCommand "omp-box-seed" {} ''
    mkdir -p $out/store $out/ext $out/bin
    cp ${files.models} $out/models.json
    cp ${files.modelKeys} $out/models.yml
    cp ${files.settings} $out/settings.json
    cp ${files.config} $out/config.yml
    cp ${files.agentsMd} $out/AGENTS.md
    cp ${files.systemTemplate} $out/SYSTEM_TEMPLATE.md
    cp ${files.keybindings} $out/keybindings.yml
    cp ${files.taskAgent} $out/task.md
    cp ${files.ablitConfig} $out/ablit.yml
    ${lib.concatStrings (lib.mapAttrsToList (name: path: let
        copy = builtins.baseNameOf (toString path);
      in ''
        cp -rL ${path} $out/store/${copy}
        ln -s ../store/${copy} $out/ext/${name}
      '')
      extensions)}
    ${lib.concatStrings (lib.mapAttrsToList (name: path: ''
        cp -L ${path} $out/bin/${name}
      '')
      seedBin)}
  '';

  sshConfig = pkgs.writeText "omp-box-ssh-config" ''
    Host *
      HostName 127.0.0.1
      Port ${toString box.port}
      User ${user}
      IdentityFile ${box.state}/ssh-key
      IdentitiesOnly yes
      BatchMode yes
      LogLevel ERROR
      UserKnownHostsFile /dev/null
      StrictHostKeyChecking no
      ConnectTimeout 5
      ServerAliveInterval 10
      ServerAliveCountMax 3
  '';

  mkBox = {
    state,
    port,
    luin ? false,
  }: let
    guest = flakeInputs.nixpkgs.lib.nixosSystem {
      specialArgs.ompBox = {
        inherit user port seedMount bots luin;
        boardPort = config.user.dev.ompBoard.port;
        inherit authRouterPort agyBots agyAccounts;
        inherit (config.user.dev.omp) agyWorkDirs;
        agyDir = "${home}/.local/share/omp/antigravity-acp";
        logins = "cubot";
        seedDir = "${state}/seed";
        metaDir = "${state}/meta";
        inherit shares;
        inherit browsers;
        sharesDir = "${state}/shares";
        authDir = "${state}/auth";
        nativesDir = "${state}/natives";
      };
      modules = [
        {
          nixpkgs.pkgs = pkgs;
          nixpkgs.overlays = lib.mkForce [];
        }
        flakeInputs.microvm.nixosModules.microvm
        ./_box/guest.nix
        {
          networking.nftables = {
            enable = true;
            ruleset = ''
              flush ruleset
              table inet omp-browser {
                chain output {
                  type filter hook output priority filter; policy accept;
                  ${hostGuard}
                }
              }
            '';
          };
        }
      ];
    };
    runner = guest.config.microvm.declaredRunner;
  in {
    inherit guest runner state port;
    run = pkgs.writeShellScript "omp-box-run" ''
      set -Eeuo pipefail
      export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.findutils pkgs.gnugrep pkgs.iproute2 pkgs.openssh pkgs.jq pkgs.python3]}
      status=${state}/status.json
      runner=${runner}
      boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)
      limit=3
      qemu=
      stopping=0
      timedout=0

      record() {
        jq -n --arg state "$1" --arg reason "$2" --argjson failures "$3" --argjson updated "$(date +%s%3N)" --arg runner "$runner" --arg boot_id "$boot_id" \
          '{state: $state, reason: (if $reason == "" then null else $reason end), failures: $failures, updated: $updated, runner: $runner, boot_id: $boot_id}' >"$status.tmp"
        mv -f "$status.tmp" "$status"
      }

      recorded_failures() {
        if [ -f "$status" ] && [ "$(jq -r '(.runner // "") + " " + (.boot_id // "")' "$status" 2>/dev/null)" = "$runner $boot_id" ]; then
          jq -r '.failures // 0' "$status" 2>/dev/null || echo 0
        else
          echo 0
        fi
      }

      blocked() {
        [ -f "$status" ] || return 1
        [ "$(jq -r '(.state // "") + " " + (.runner // "") + " " + (.boot_id // "")' "$status" 2>/dev/null || true)" = "failed $runner $boot_id" ]
      }

      hold() {
        while blocked; do
          sleep 5 &
          wait $! || true
        done
      }

      fail() {
        trap - ERR
        local reason=$1 count=$((previous + 1))
        if [ "$count" -ge "$limit" ]; then
          reason="$reason; gave up after $count failed starts in a row (omp-box retry to try again)"
          echo "omp-box: $reason" >&2
          record failed "$reason" "$count" || echo "omp-box: could not write $status" >&2
          hold
        else
          echo "omp-box: $reason" >&2
          record crashed "$reason" "$count" || echo "omp-box: could not write $status" >&2
        fi
        exit 1
      }

      on_signal() {
        [ -n "$qemu" ] || exit 0
        stopping=1
        kill -TERM "$qemu" 2>/dev/null || true
      }

      trap on_signal TERM INT
      trap '[ -z "$qemu" ] || kill -TERM "$qemu" 2>/dev/null || true' EXIT

      previous=0
      hold
      previous=$(recorded_failures)
      trap 'fail "setup failed at line $LINENO: $BASH_COMMAND (exit $?)"' ERR

      mkdir -p ${state}/shares ${state}/grants ${state}/natives ${state}/auth ${state}/seed ${state}/meta ${home}/.omp/natives ${home}/.local/share/omp/antigravity-acp
      # The grants omp-box writes name the paths, and the guest needs the uid those paths' files belong to: that is
      # how omp-shares maps a granted folder to the bot it was granted to (see _box/guest.nix). This is the
      # service's own uid, since the box runs as the host user.
      id -u >${state}/meta/host-uid
      # A browser's profile is the box user's folder on a share, but chromium runs as the bot, which reaches it
      # through its view of the grant (omp-shares) and so writes it as its own whatever chromium sets on it. A link
      # a previous guest left at the path is removed, never walked: the box is down, and the host user owns it.
      ${lib.concatMapStringsSep "\n" (browser: ''
        profile=${lib.escapeShellArg browser.profile}
        [ ! -L "$profile" ] || rm -f "$profile"
        mkdir -p "$profile" 2>/dev/null || true
      '') (lib.attrValues browsers)}
      [ -e ${state}/meta/manifest ] || : >${state}/meta/manifest
      rm -f ${state}/id_ed25519
      [ -f ${state}/ssh-key ] || ssh-keygen -q -t ed25519 -N "" -C omp-box -f ${state}/ssh-key
      cp ${state}/ssh-key.pub ${state}/auth/authorized_keys
      # The host user's own logins for the one boxed bot that works with them: the guest cannot read the user's 0600
      # ~/.config/gh, ~/Tokens or CLI config and only root there could, so the host copies what that bot needs into
      # the auth share, which the guest installs in the bot's home. A re-login on the host reaches the box when it
      # next starts.
      if [ -r ${home}/.config/gh/hosts.yml ]; then
        install -m 600 ${home}/.config/gh/hosts.yml ${state}/auth/gh-hosts.yml
      else
        rm -f ${state}/auth/gh-hosts.yml
      fi
      rm -rf ${state}/auth/logins
      install -d -m 700 ${state}/auth/logins ${state}/auth/logins/Tokens
      # The token files the bot reads by name. ~/Tokens also holds the user's multi-megabyte backups, and the box's
      # root filesystem is a tmpfs, so only files that could be a credential come along: every one of them is small.
      find ${home}/Tokens -maxdepth 1 -type f -size -1048576c -exec cp -a -t ${state}/auth/logins/Tokens {} + 2>/dev/null ||
        echo "omp-box: cannot copy every token file from ${home}/Tokens into the auth share" >&2
      ${lib.concatMapStringsSep "\n" (path: ''
          if [ -e ${home}/${path} ]; then
            mkdir -p "$(dirname ${state}/auth/logins/${path})"
            cp -a ${home}/${path} ${state}/auth/logins/${path} 2>/dev/null ||
              echo "omp-box: cannot copy ~/${path} into the auth share" >&2
          fi
        '')
        loginPaths}
      # Only the bot reads this copy, and what is in it is tokens and live CLI sessions: the guest unpacks it as
      # itself, so its modes have to be the owner's alone.
      chmod -R go-rwx ${state}/auth/logins
      # Each boxed bot's board token, which the guest installs in that bot's home at boot: the shared copy stays
      # unreadable to every bot user, and root in the box hands it over (see omp-logins in _box/guest.nix).
      ${lib.concatMapStringsSep "\n" (bot: ''
          boardToken=${lib.escapeShellArg "${config.user.dev.ompBoard.stateDir}/tokens/${bot.name}"}
          if [ -r "$boardToken" ]; then
            install -m 400 "$boardToken" ${state}/auth/board-${bot.user}
          else
            rm -f ${state}/auth/board-${bot.user}
            echo "omp-box: no board token for ${bot.name}, so ${bot.name} has no board access this boot" >&2
          fi
        '')
        bots}
      # Sweep's own folder: the user drops a Firefox logins export into inbox/, and the bot works beside it. Nothing
      # else on this machine writes there, and no other box user can reach it.
      install -d -m 700 ${home}/sweep-workbench ${home}/sweep-workbench/inbox
      # The history Sweep dates each account by: that one file, places.sqlite, and never logins.json, key4.db or
      # cookies.
      rm -rf ${state}/auth/history
      install -d -m 700 ${state}/auth/history
      # The database is copied with its write-ahead log and the copy is what sqlite opens: a live places.sqlite is
      # not read through a read-only handle while its profile writes to it, and a copy of the pair is exactly the state
      # sqlite itself recovers to, since an incomplete frame at the end is dropped. The profile's own files are only
      # read. A profile that clears its history on close has the newest file and nothing dated in it, so the snapshot
      # comes from the newest profile that still remembers dated visits: that is the history worth dating accounts by.
      snapshot=${state}/auth/history/places.sqlite
      rm -f "$snapshot.new"
      history=
      for db in $(ls -t ${home}/.librewolf/*/places.sqlite ${home}/.mozilla/firefox/*/places.sqlite 2>/dev/null); do
        [ -s "$db" ] || continue
        rm -f "$snapshot.new"
        dated=$(timeout 60 ${historySnapshot} "$db" "$snapshot.new" 2>/dev/null) || dated=
        case $dated in "" | *[!0-9]*) dated=0 ;; esac
        if [ "$dated" -gt 0 ] && mv -f "$snapshot.new" "$snapshot"; then history=$db; break; fi
      done
      rm -f "$snapshot.new"
      if [ -n "$history" ]; then
        chmod 400 "$snapshot"
        echo "omp-box: snapshotted $history for Sweep ($dated visited pages carry a date)" >&2
      else
        rm -f "$snapshot"
        echo "omp-box: no profile gave a consistent copy with dated history, so Sweep gets none" >&2
      fi
      cp -al ${home}/.omp/natives/. ${state}/natives/ 2>/dev/null || cp -a ${home}/.omp/natives/. ${state}/natives/
      free=0
      for _ in $(seq 60); do
        if [ -z "$(ss -Hltn 'sport = :${toString port}')" ]; then
          free=1
          break
        fi
        sleep 0.5
      done
      [ "$free" = 1 ] || fail "127.0.0.1:${toString port} is still taken after 30s, so the box cannot forward its sshd there"
      rm -f ${state}/omp-box.sock
      cd ${state}

      record starting "" "$previous"
      : >${state}/qemu.err
      exec 3> >(exec tee -a ${state}/box.log ${state}/qemu.err >&2)
      tee=$!
      started=$(date +%s)
      ${runner}/bin/microvm-run </dev/null >${state}/console.log 2>&3 &
      qemu=$!

      up=0
      while kill -0 "$qemu" 2>/dev/null; do
        lived=$(($(date +%s) - started))
        if [ "$up" = 0 ]; then
          if timeout 10 ssh -q -p ${toString port} -i ${state}/ssh-key \
               -o LogLevel=ERROR -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
               -o BatchMode=yes -o ConnectTimeout=1 -o ServerAliveInterval=2 -o ServerAliveCountMax=1 ${user}@127.0.0.1 \
               test -e /run/omp-box/ready 2>/dev/null; then
            up=1
            record up "" "$previous"
          elif [ "$lived" -ge 300 ] && [ "$timedout" = 0 ]; then
            timedout=1
            kill -TERM "$qemu" 2>/dev/null || true
          fi
        elif [ "$up" = 1 ] && [ "$lived" -ge 120 ]; then
          up=2
          previous=0
          record up "" 0
        fi
        sleep 1 &
        wait $! || true
      done

      rc=0
      wait "$qemu" || rc=$?
      qemu=
      exec 3>&-
      wait "$tee" 2>/dev/null || true
      lived=$(($(date +%s) - started))
      if [ "$stopping" = 1 ]; then
        rm -f "$status"
        exit 0
      fi
      last=$(grep -v -e '^[[:space:]]*$' -e 'terminating on signal' ${state}/qemu.err | tail -n 1 || true)
      [ "$timedout" = 0 ] || fail "the guest's sshd did not answer on 127.0.0.1:${toString port} within 300s (see ${state}/console.log)"
      [ "$up" != 0 ] || fail "qemu exited with code $rc before the guest's sshd answered on 127.0.0.1:${toString port}''${last:+: $last}"
      [ "$rc" = 0 ] || [ "$lived" -ge 120 ] || fail "qemu exited with code $rc after ''${lived}s''${last:+: $last}"
      echo "omp-box: qemu exited with code $rc after ''${lived}s''${last:+: $last}" >&2
      record crashed "qemu exited with code $rc after ''${lived}s''${last:+: $last}" 0
      exit 1
    '';
  };

  box = mkBox {
    state = "${home}/.local/state/omp-box";
    port = 22422;
  };
  luinBox = mkBox {
    inherit (box) state port;
    luin = true;
  };

  pkg = pkgs.callPackage ./_box {
    inherit user;
    inherit shares;
    inherit (inputPackages.oh-my-pi) omp;
    interactiveEnv = lib.optionalAttrs (config.environment.variables ? PI_AGY_ACCOUNTS) {
      inherit (config.environment.variables) PI_AGY_ACCOUNTS PI_AGY_DIRS PI_AGY_PATH PI_AGY_MCP_RELAY;
    };
  };

  selftestBox = mkBox {
    state = "/tmp/omp-box-selftest/omp-box";
    port = 22499;
  };
  selftest = pkgs.writeShellApplication {
    name = "omp-box-selftest";
    runtimeInputs = [pkgs.coreutils pkgs.gnugrep pkgs.iproute2 pkgs.openssh pkgs.jq];
    text = ''
      root=${builtins.dirOf selftestBox.state}
      state=${selftestBox.state}
      status=$state/status.json
      port=${toString selftestBox.port}
      home=''${HOME:?omp-box-selftest needs HOME}
      work=$(mktemp -d)
      pid=
      failed=0

      pass() { echo "PASS: $*"; }
      flunk() {
        echo "FAIL: $*"
        failed=1
      }
      die() {
        echo "FAIL: $*"
        exit 1
      }
      cleanup() {
        if [ -n "$pid" ]; then
          kill -TERM "$pid" 2>/dev/null || true
          wait "$pid" 2>/dev/null || true
        fi
        [ ! -d "$state/shares" ] || chmod 700 "$state/shares"
        rm -rf "$root" "$work"
      }
      trap cleanup EXIT
      box() {
        ssh -q -p "$port" -i "$state/ssh-key" -o LogLevel=ERROR -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
          -o BatchMode=yes -o ConnectTimeout=5 ${user}@127.0.0.1 "$@"
      }
      field() { jq -r ".$1 // empty" "$status" 2>/dev/null || true; }
      await_state() {
        local want=$1 secs=$2
        for _ in $(seq "$secs"); do
          [ "$(field state)" = "$want" ] && return 0
          [ -z "$pid" ] || kill -0 "$pid" 2>/dev/null || return 1
          sleep 1
        done
        return 1
      }
      boot() {
        env -i HOME="$home" ${selftestBox.run} </dev/null >"$1" 2>&1 &
        pid=$!
      }

      [ -z "$(ss -Hltn "sport = :$port")" ] || die "127.0.0.1:$port is already taken"

      echo "== a) fresh state, env -i like finit"
      rm -rf "$root"
      boot "$work/a.log"
      if await_state up 180; then
        pass "status.json reached up ($(jq -c . "$status"))"
      else
        echo "--- run-script output:"
        tail -n 20 "$work/a.log"
        die "status.json did not reach up within 180s (state: $(field state), reason: $(field reason))"
      fi
      if [ "$(field runner)" = ${selftestBox.runner} ]; then pass "status.json names the runner"; else flunk "status.json runner is $(field runner)"; fi
      if box true; then pass "ssh into the box works"; else flunk "ssh into the box failed"; fi
      for mount in ${lib.escapeShellArgs (map (s: s.mountPoint) selftestBox.guest.config.microvm.shares)}; do
        # The share views are root-only, so read the mount table instead of stat-ing the paths.
        if box grep -q " $mount " /proc/self/mountinfo; then pass "share mounted at $mount"; else flunk "share not mounted at $mount"; fi
      done
      if box test -e /run/omp-box/ready; then pass "the box is ready (/run/omp-box/ready)"; else flunk "the box never became ready"; fi
      if [ "$(box id -u cubot 2>/dev/null)" = "2001" ]; then pass "cubot is the box's own Unix user"; else flunk "cubot is not uid 2001 in the box"; fi
      if box sudo -n -u cubot sudo -n true 2>/dev/null; then flunk "cubot can sudo in the box"; else pass "cubot cannot sudo in the box"; fi
      if [ "$(box id -u baobot 2>/dev/null)" = "2002" ]; then pass "baobot is the box's own Unix user"; else flunk "baobot is not uid 2002 in the box"; fi
      if box sudo -n -u baobot sudo -n true 2>/dev/null; then flunk "baobot can sudo in the box"; else pass "baobot cannot sudo in the box"; fi
      if [ "$(box id -u regal 2>/dev/null)" = "2003" ]; then pass "regal is the box's own Unix user"; else flunk "regal is not uid 2003 in the box"; fi
      if box sudo -n -u regal sudo -n true 2>/dev/null; then flunk "regal can sudo in the box"; else pass "regal cannot sudo in the box"; fi
      if [ "$(box id -u mintbot 2>/dev/null)" = "2006" ]; then pass "mintbot is the box's own Unix user"; else flunk "mintbot is not uid 2006 in the box"; fi
      if box sudo -n -u mintbot sudo -n true 2>/dev/null; then flunk "mintbot can sudo in the box"; else pass "mintbot cannot sudo in the box"; fi
      kill -TERM "$pid"
      rc=0
      wait "$pid" || rc=$?
      pid=
      if [ "$rc" = 0 ]; then pass "TERM stops the box with exit 0"; else flunk "TERM left exit code $rc"; fi
      if [ ! -e "$status" ]; then pass "a clean stop clears status.json"; else flunk "status.json after stop: $(jq -c . "$status")"; fi
      if [ -z "$(ss -Hltn "sport = :$port")" ]; then pass "qemu released 127.0.0.1:$port"; else flunk "127.0.0.1:$port still taken after stop"; fi

      echo "== b) unusable share source"
      rm -rf "$state/shares"
      : >"$state/shares"
      for attempt in 1 2; do
        rc=0
        env -i HOME="$home" ${selftestBox.run} </dev/null >"$work/b$attempt.log" 2>&1 || rc=$?
        if [ "$rc" != 0 ]; then pass "attempt $attempt exits $rc"; else flunk "attempt $attempt exited 0"; fi
        if grep -q '^omp-box: ' "$work/b$attempt.log"; then
          pass "attempt $attempt says: $(grep '^omp-box: ' "$work/b$attempt.log" | tail -n 1)"
        else
          flunk "attempt $attempt printed no omp-box: error"
        fi
        if [ "$(field state)/$(field failures)" = "crashed/$attempt" ]; then pass "status crashed, failures $attempt"; else flunk "status after attempt $attempt: $(jq -c . "$status")"; fi
      done
      boot "$work/b3.log"
      if await_state failed 30; then
        pass "attempt 3 marks the box failed: $(field reason)"
      else
        flunk "attempt 3 did not mark the box failed: $(jq -c . "$status" 2>/dev/null)"
      fi
      if [ "$(field failures)" = 3 ]; then pass "failures 3"; else flunk "failures $(field failures)"; fi
      if field reason | grep -q 'omp-box retry'; then pass "the reason points at omp-box retry"; else flunk "the reason does not mention omp-box retry"; fi
      sleep 8
      if kill -0 "$pid" 2>/dev/null; then pass "the failed run blocks instead of exiting"; else flunk "the failed run exited, so finit would respawn it"; fi
      if env -i HOME="$home" XDG_STATE_HOME="$root" ${pkg}/bin/omp-box retry; then pass "omp-box retry clears the failure"; else flunk "omp-box retry failed"; fi
      unblocked=0
      for _ in $(seq 15); do
        if ! kill -0 "$pid" 2>/dev/null; then
          unblocked=1
          break
        fi
        sleep 1
      done
      if [ "$unblocked" = 1 ]; then
        rc=0
        wait "$pid" || rc=$?
        pid=
        pass "retry unblocks the waiting run (exit $rc, finit respawns it)"
      else
        flunk "the run still waits after omp-box retry"
      fi
      retry=0
      env -i HOME="$home" XDG_STATE_HOME="$root" ${pkg}/bin/omp-box retry >/dev/null 2>&1 || retry=$?
      if [ "$retry" != 0 ]; then pass "omp-box retry refuses when the box is not failed"; else flunk "omp-box retry succeeded on a box that is not failed"; fi

      echo "== c) share source qemu cannot open"
      rm -f "$state/shares"
      mkdir "$state/shares"
      chmod 000 "$state/shares"
      rc=0
      env -i HOME="$home" ${selftestBox.run} </dev/null >"$work/c.log" 2>&1 || rc=$?
      if [ "$rc" != 0 ]; then pass "the run exits $rc"; else flunk "the run exited 0"; fi
      if [ "$(field state)/$(field failures)" = crashed/1 ]; then pass "status crashed, failures 1"; else flunk "status: $(jq -c . "$status")"; fi
      if field reason | grep -q 'fsdev'; then pass "the reason carries qemu's error: $(field reason)"; else flunk "the reason lacks qemu's error: $(field reason)"; fi
      if grep -q 'fsdev' "$state/box.log"; then pass "qemu's stderr is in box.log"; else flunk "box.log lacks qemu's stderr"; fi

      if [ "$failed" = 0 ]; then echo "omp-box-selftest: all passed"; else die "omp-box-selftest: some checks failed"; fi
    '';
  };
in {
  options.user.dev = {
    ompBoxHostCdp = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options.ports = lib.mkOption {
          type = lib.types.listOf lib.types.port;
          description = ''
            The ports the browser answers on, as the box reaches the host's loopback at 10.0.2.2: the port in
            front of it, and the DevTools behind that one.
          '';
        };
      });
      default = {};
      description = ''
        Browsers on the host that the box can reach, keyed by the boxed bot that owns each. Every other box user
        is refused at each port, because DevTools carries whatever that browser is signed in to.
      '';
    };
    ompBoxHostServices = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options.ports = lib.mkOption {
          type = lib.types.listOf lib.types.port;
          description = "Host loopback ports reachable at 10.0.2.2 by the named boxed bot.";
        };
      });
      default = {};
      description = "Host loopback services reachable from the box, keyed by the boxed bot that owns each.";
    };
  };
  config = {
    user = {
      persist.directories = [".local/state/omp-box"];
      dev = {
        ompBoard.boxedBots = map (bot: bot.name) bots;
        ompBot.boxSeed = {
          path = "${seed}";
          current = "${box.state}/seed/current";
        };
        ompBoxHostServices = lib.genAttrs (map (bot: bot.name) bots) (_: {
          ports = [config.user.dev.ompBoard.port authRouterPort];
        });
      };
      files.".config/omp-bot/box.env".text = ''
        export OMP_BOT_BOX_SSH_CONFIG=${sshConfig}
        export OMP_BOT_BOX_STATUS=${box.state}/status.json
        export OMP_BOT_BOX_EXT=${seedMount}/current/ext
        export OMP_BOT_BOX_PATH=${seedMount}/current/bin
        # Which guest user each boxed bot runs as, and the folders inside the user's home that bot also gets;
        # omp-bot-box refuses a bot this list leaves out, so every bot user the box has is named in finix.
        export OMP_BOT_BOX_USERS=${lib.escapeShellArg (builtins.toJSON (lib.listToAttrs (map (bot:
            lib.nameValuePair bot.name {
              inherit (bot) user folders;
              home = "/home/${bot.user}";
            })
          bots)))}
        unset OMP_BOT_EXTENSION
      '';
    };
    finix.persistence.homeServices = ["omp-box" "omp-box-auth-router" "omp-box-grants" "omp-box-proxy" "omp-box-seed"];
    environment.systemPackages = [pkg];
    system.build.ompBoxRunner = box.runner;
    system.build.ompBoxLuinRunner = luinBox.runner;
    system.build.ompBoxSeed = seed;
    system.build.ompBoxSelftest = selftest;
    system.build.ompBox = pkg;

    finit.services.omp-box-grants = {
      description = "re-apply omp box folder grants";
      inherit user;
      reload-signal = "none";
      respawn = true;
      log = true;
      environment = {
        HOME = home;
        XDG_STATE_HOME = "${home}/.local/state";
      };
      command = "${pkgs.writeShellScript "omp-box-grants" ''
        set -euo pipefail
        export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.openssh]}
        while :; do
          if ssh -q -p ${toString box.port} -i ${box.state}/ssh-key \
               -o LogLevel=ERROR -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
               -o BatchMode=yes -o ConnectTimeout=1 -o ServerAliveInterval=2 -o ServerAliveCountMax=1 ${user}@127.0.0.1 \
               test -e /run/omp-box/ready 2>/dev/null; then
            if ${pkg}/bin/omp-box reconcile; then
              sleep 30
            else
              echo "omp-box-grants: omp-box reconcile failed, trying again in 2s" >&2
              sleep 2
            fi
          else
            sleep 2
          fi
        done
      ''}";
    };

    finit.services.omp-box-seed = {
      description = "copy what omp in the box loads into its seed share";
      inherit user;
      reload-signal = "none";
      respawn = true;
      log = true;
      environment.HOME = home;
      command = "${pkgs.writeShellScript "omp-box-seed" ''
        set -euo pipefail
        export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.findutils pkgs.openssh]}
        trap 'echo "omp-box-seed: failed at line $LINENO: $BASH_COMMAND" >&2' ERR
        dir=${box.state}/seed
        gen=${builtins.baseNameOf seed}
        mkdir -p "$dir"
        if [ ! -d "$dir/$gen" ]; then
          rm -rf "$dir/.in"
          cp -r ${seed} "$dir/.in"
          chmod -R u+w,go+rX "$dir/.in"
          mv -T "$dir/.in" "$dir/$gen"
        fi
        touch "$dir/$gen"
        ln -sfn "$gen" "$dir/.current"
        mv -T "$dir/.current" "$dir/current"
        find "$dir" -mindepth 1 -maxdepth 1 -type d -name '*-omp-box-seed' -printf '%T@ %p\n' | sort -rn | tail -n +11 | cut -d' ' -f2- | xargs -r rm -rf
        if ssh -q -p ${toString box.port} -i ${box.state}/ssh-key \
             -o LogLevel=ERROR -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
             -o BatchMode=yes -o ConnectTimeout=5 ${user}@127.0.0.1 sudo -n systemctl restart omp-seed 2>/dev/null; then
          echo "omp-box-seed: the box now loads $gen"
        else
          echo "omp-box-seed: $gen is in place; the box is not up, so it reads it when it boots"
        fi
        exec sleep infinity
      ''}";
    };

    finit.services.omp-box-proxy = {
      description = "omp gateway proxy";
      inherit user;
      reload-signal = "none";
      respawn = true;
      log = true;
      environment = {
        CREST_AUTH = "${inputPackages.auth-router.default}/bin/crest-auth";
        AUTH_ROUTER_SOCKET = "${config.user.runtimeDir}/auth-router-restricted.sock";
        HOME = home;
      };
      command = "${proxy}/bin/omp-gateway-proxy";
    };
    finit.services.omp-box-auth-router = {
      description = "auth-router's restricted socket for the omp box";
      inherit user;
      reload-signal = "none";
      respawn = true;
      log = true;
      command = "${pkgs.socat}/bin/socat TCP-LISTEN:${toString authRouterPort},bind=127.0.0.1,reuseaddr,fork UNIX-CONNECT:${config.user.runtimeDir}/auth-router-restricted.sock";
    };
    finit.services.omp-box = {
      description = "omp NixOS microVM";
      inherit user;
      conditions =
        lib.optional (config.finit.tasks ? modprobe) "task/modprobe/success"
        ++ lib.optional (config.finit.tasks ? omp-board-tokens) "task/omp-board-tokens/success";
      reload-signal = "none";
      respawn = true;
      log = true;
      environment.HOME = home;
      command = "${box.run}";
    };
  };
}
