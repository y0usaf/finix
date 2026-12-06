{
  config,
  lib,
  pkgs,
  generators,
  ...
}: let
  schemes = {
    dark = {
      colors = {
        color0 = "#1F1F1E";
        color1 = "#E5482A";
        color2 = "#7DB343";
        color3 = "#F5A833";
        color4 = "#5B8FC7";
        color5 = "#B57BA6";
        color6 = "#2BB0A8";
        color7 = "#ECE7DC";
        color8 = "#6E6A62";
        color9 = "#FF6B3D";
        color10 = "#9CCB5E";
        color11 = "#FFC75F";
        color12 = "#82AEDD";
        color13 = "#CF9AC2";
        color14 = "#5CD3CA";
        color15 = "#F4F1EA";
      };
      special = {
        background = "#1F1F1E";
        foreground = "#ECE7DC";
        cursor = "#ED5C1C";
      };
    };
    light = {
      colors = {
        color0 = "#F4F1EA";
        color1 = "#C8401A";
        color2 = "#4E7A3A";
        color3 = "#A86B0C";
        color4 = "#2F5D8A";
        color5 = "#8A4F7D";
        color6 = "#218C87";
        color7 = "#292928";
        color8 = "#9A958A";
        color9 = "#ED5C1C";
        color10 = "#5E8F2E";
        color11 = "#F5A833";
        color12 = "#2F5D8A";
        color13 = "#8A4F7D";
        color14 = "#2BB0A8";
        color15 = "#1F1F1E";
      };
      special = {
        background = "#F4F1EA";
        foreground = "#292928";
        cursor = "#ED5C1C";
      };
    };
  };

  uiFont = config.user.ui.fonts.mainFontName;

  shared = {
    fontUi = "'${uiFont}', 'IBM Plex Sans', sans-serif";
    fontMono = "'IBM Plex Mono', '${uiFont}', monospace";
    fontIcon = "'Symbols Nerd Font', '${uiFont}', sans-serif";
    fsXs = "10.5px";
    fsS = "11.5px";
    fsM = "13px";
    fsL = "15px";
    fsXl = "20px";
    radiusXs = "6px";
    radiusS = "8px";
    radiusM = "12px";
    radiusL = "16px";
    radiusCapsule = "22px";
    space1 = "2px";
    space2 = "4px";
    space3 = "8px";
    space4 = "12px";
    space5 = "16px";
    space6 = "24px";
    durFast = "120ms";
    dur = "180ms";
    durSlow = "320ms";
    loop = "1.2s";
    ease = "cubic-bezier(0.2, 0.7, 0.2, 1)";
    easeOut = "cubic-bezier(0.16, 1, 0.3, 1)";
  };

  tokens = {
    dark = let
      s = schemes.dark;
      c = s.colors;
    in {
      t1 = c.color7;
      t2 = "#BDB8AD";
      t3 = "#8F8A80";
      t4 = c.color8;
      ink2 = "rgba(236, 231, 220, 0.72)";
      ink3 = "rgba(236, 231, 220, 0.48)";
      ink4 = "rgba(236, 231, 220, 0.16)";
      bg = s.special.background;
      bgSunk = "#191918";
      bg1 = "#252523";
      bg2 = "#2D2C2A";
      bg3 = "#373633";
      card = "#252523";
      raise = "#2D2C2A";
      glass = "rgba(31, 31, 30, 0.84)";
      popBg = "rgba(45, 44, 42, 0.96)";
      topbarBg = "rgba(31, 31, 30, 0.72)";
      well = "rgba(236, 231, 220, 0.035)";
      dim = "rgba(0, 0, 0, 0.55)";
      capsule = "#141413";
      capsuleFg = c.color7;
      line = "rgba(236, 231, 220, 0.1)";
      line2 = "rgba(236, 231, 220, 0.15)";
      line3 = "rgba(236, 231, 220, 0.24)";
      hover = "rgba(236, 231, 220, 0.06)";
      press = "rgba(236, 231, 220, 0.11)";
      rim = "rgba(236, 231, 220, 0.09)";
      accent = s.special.cursor;
      accentFg = s.special.background;
      accentInk = "#FF8A5C";
      accentFill = "#C8401A";
      accent2 = c.color9;
      ok = c.color10;
      okFill = "#3E652D";
      warn = c.color11;
      err = "#FF5D5D";
      errFill = "#B52C2C";
      info = c.color12;
      live = c.color13;
      liveFill = "#75416A";
      cyan = c.color14;
      shadow1 = "0 1px 2px rgba(0, 0, 0, 0.45)";
      shadow2 = "0 10px 28px -10px rgba(0, 0, 0, 0.68)";
      shadow3 = "0 24px 60px -18px rgba(0, 0, 0, 0.8)";
      sheetIn = "inset 0 1px 0 rgba(236, 231, 220, 0.09)";
      sheetDrop = "0 1px 2px rgba(0, 0, 0, 0.45), 0 16px 40px -16px rgba(0, 0, 0, 0.72)";
      capsuleRim = "linear-gradient(180deg, rgba(236, 231, 220, 0.14), rgba(236, 231, 220, 0.04) 40%, rgba(236, 231, 220, 0.07))";
      capsuleShadow = "0 0 0 0.5px rgba(0, 0, 0, 0.55), 0 1px 2px rgba(0, 0, 0, 0.35), 0 10px 28px -10px rgba(0, 0, 0, 0.68)";
    };
    light = let
      s = schemes.light;
      c = s.colors;
    in {
      t1 = c.color7;
      t2 = "#55534E";
      t3 = "#716D65";
      t4 = c.color8;
      ink2 = "rgba(41, 41, 40, 0.68)";
      ink3 = "rgba(41, 41, 40, 0.46)";
      ink4 = "rgba(41, 41, 40, 0.16)";
      bg = s.special.background;
      bgSunk = "#EBE7DD";
      bg1 = "#ECE8DF";
      bg2 = "#FAF8F3";
      bg3 = "#E3DDD1";
      card = "#FAF8F3";
      raise = "#ECE8DF";
      glass = "rgba(244, 241, 234, 0.86)";
      popBg = "rgba(250, 248, 243, 0.94)";
      topbarBg = "rgba(244, 241, 234, 0.78)";
      well = "rgba(250, 248, 243, 0.68)";
      dim = "rgba(244, 241, 234, 0.52)";
      capsule = "#1F1F1E";
      capsuleFg = "#ECE7DC";
      line = "rgba(41, 41, 40, 0.1)";
      line2 = "rgba(41, 41, 40, 0.15)";
      line3 = "rgba(41, 41, 40, 0.24)";
      hover = "rgba(41, 41, 40, 0.055)";
      press = "rgba(41, 41, 40, 0.1)";
      rim = "rgba(255, 255, 255, 0.75)";
      accent = s.special.cursor;
      accentFg = "#FFFFFF";
      accentInk = c.color1;
      accentFill = c.color1;
      accent2 = c.color1;
      ok = c.color2;
      okFill = "#3E652D";
      warn = c.color3;
      err = "#C83428";
      errFill = "#B52C2C";
      info = c.color4;
      live = c.color5;
      liveFill = "#75416A";
      cyan = c.color6;
      shadow1 = "0 1px 2px rgba(41, 36, 28, 0.08)";
      shadow2 = "0 12px 30px -14px rgba(41, 36, 28, 0.24)";
      shadow3 = "0 28px 64px -24px rgba(41, 36, 28, 0.32)";
      sheetIn = "inset 0 1px 0 rgba(255, 255, 255, 0.85), inset 0 0 0 1px rgba(41, 41, 40, 0.08)";
      sheetDrop = "0 1px 2px rgba(41, 36, 28, 0.08), 0 18px 44px -18px rgba(41, 36, 28, 0.26)";
      capsuleRim = "linear-gradient(180deg, rgba(236, 231, 220, 0.16), rgba(236, 231, 220, 0.04) 40%, rgba(236, 231, 220, 0.08))";
      capsuleShadow = "0 0 0 0.5px rgba(41, 36, 28, 0.28), 0 1px 2px rgba(41, 36, 28, 0.16), 0 10px 26px -10px rgba(41, 36, 28, 0.34)";
    };
  };

  mkTomoeTheme = mode: let
    t = tokens.${mode};
  in
    generators.sourceFile "tomoe-theme-${mode}.css" (generators.cssSource [
      {
        select = ":root";
        set = [
          ["--t1" t.t1]
          ["--t2" t.t2]
          ["--t3" t.t3]
          ["--t4" t.t4]
          ["--bg" t.bg]
          ["--bg-1" t.bg1]
          ["--bg-2" t.bg2]
          ["--bg-3" t.bg3]
          ["--glass" t.glass]
          ["--capsule" t.capsule]
          ["--capsule-fg" t.capsuleFg]
          ["--capsule-accent-fg" tokens.dark.accentFg]
          ["--capsule-ok" tokens.dark.ok]
          ["--capsule-warn" tokens.dark.warn]
          ["--capsule-err" tokens.dark.err]
          ["--capsule-info" tokens.dark.info]
          ["--capsule-live" tokens.dark.live]
          ["--line" t.line]
          ["--line-2" t.line2]
          ["--line-3" t.line3]
          ["--hover" t.hover]
          ["--press" t.press]
          ["--rim" t.rim]
          ["--accent" t.accent]
          ["--accent-fg" t.accentFg]
          ["--accent-ink" t.accentInk]
          ["--accent-fill" t.accentFill]
          ["--ok" t.ok]
          ["--warn" t.warn]
          ["--err" t.err]
          ["--info" t.info]
          ["--live" t.live]
          ["--radius-xs" shared.radiusXs]
          ["--radius-s" shared.radiusS]
          ["--radius-m" shared.radiusM]
          ["--radius-l" shared.radiusL]
          ["--radius-capsule" shared.radiusCapsule]
          ["--space-1" shared.space1]
          ["--space-2" shared.space2]
          ["--space-3" shared.space3]
          ["--space-4" shared.space4]
          ["--space-5" shared.space5]
          ["--space-6" shared.space6]
          ["--font-ui" shared.fontUi]
          ["--font-mono" shared.fontMono]
          ["--font-icon" shared.fontIcon]
          ["--fs-xs" shared.fsXs]
          ["--fs-s" shared.fsS]
          ["--fs-m" shared.fsM]
          ["--fs-l" shared.fsL]
          ["--fs-xl" shared.fsXl]
          ["--dur-fast" shared.durFast]
          ["--dur" shared.dur]
          ["--dur-slow" shared.durSlow]
          ["--loop" shared.loop]
          ["--loop-state" "running"]
          ["--ease" shared.ease]
          ["--ease-out" shared.easeOut]
          ["--shadow-1" t.shadow1]
          ["--shadow-2" t.shadow2]
          ["--shadow-3" t.shadow3]
        ];
      }
      {
        at = "@media (prefers-reduced-motion: reduce)";
        rules = [
          {
            select = ":root";
            set = [
              ["--dur-fast" "0ms"]
              ["--dur" "0ms"]
              ["--dur-slow" "0ms"]
              ["--loop-state" "paused"]
            ];
          }
        ];
      }
    ]);

  mkTernTheme = mode: let
    t = tokens.${mode};
    s = schemes.${mode};
    c = s.colors;
  in
    generators.sourceFile "finix-${mode}.css" (generators.cssSource [
      {
        select = ":root";
        set = [
          ["color-scheme" mode]
          ["--page" t.bg]
          ["--panel" t.bg]
          ["--card" t.card]
          ["--raise" t.raise]
          ["--code-bg" t.bgSunk]
          ["--tbl-head" t.bgSunk]
          ["--fog" t.bg1]
          ["--pop-bg" t.popBg]
          ["--modal-bg" t.popBg]
          ["--topbar-bg" t.topbarBg]
          ["--well" t.well]
          ["--well-line" t.line]
          ["--chip-bg" t.hover]
          ["--glass-hi" t.rim]
          ["--dim" t.dim]
          ["--t1" t.t1]
          ["--t2" t.t2]
          ["--t3" t.t3]
          ["--t4" t.t4]
          ["--ink" t.t1]
          ["--ink2" t.ink2]
          ["--ink3" t.ink3]
          ["--ink4" t.ink4]
          ["--l1" t.hover]
          ["--l2" t.line]
          ["--l3" t.line2]
          ["--l4" t.line3]
          ["--accent" t.accent]
          ["--accent-ink" t.accentInk]
          ["--accent-fill" t.accentFill]
          ["--a1" t.accent]
          ["--a2" t.accent2]
          ["--grad-ink" t.accentFg]
          ["--ok" t.ok]
          ["--ok-fill" t.okFill]
          ["--warn" t.warn]
          ["--bad" t.err]
          ["--bad-fill" t.errFill]
          ["--live" t.live]
          ["--live-fill" t.liveFill]
          ["--ink-pen" t.accentInk]
          ["--ink-pen-fill" t.accentFill]
          ["--sf-info" t.info]
          ["--sf-muted" t.t3]
          ["--r-chip" shared.radiusXs]
          ["--r-ctl" shared.radiusS]
          ["--r-card" shared.radiusM]
          ["--r-panel" shared.radiusL]
          ["--sans" shared.fontUi]
          ["--mono" shared.fontMono]
          ["--ease" shared.ease]
          ["--out" shared.easeOut]
          ["--sheet-in" t.sheetIn]
          ["--sheet-drop" t.sheetDrop]
          ["--tv-bg" s.special.background]
          ["--tv-fg" s.special.foreground]
          ["--tv-cur" s.special.cursor]
          ["--tv-cur-ink" s.special.background]
          ["--ansi0" c.color0]
          ["--ansi1" c.color1]
          ["--ansi2" c.color2]
          ["--ansi3" c.color3]
          ["--ansi4" c.color4]
          ["--ansi5" c.color5]
          ["--ansi6" c.color6]
          ["--ansi7" c.color7]
          ["--ansi8" c.color8]
          ["--ansi9" c.color9]
          ["--ansi10" c.color10]
          ["--ansi11" c.color11]
          ["--ansi12" c.color12]
          ["--ansi13" c.color13]
          ["--ansi14" c.color14]
          ["--ansi15" c.color15]
          ["--tk-comment" t.t3]
          ["--tk-doc" t.cyan]
          ["--tk-keyword" t.live]
          ["--tk-function" t.info]
          ["--tk-macro" t.accentInk]
          ["--tk-variable" t.t1]
          ["--tk-property" t.info]
          ["--tk-string" t.ok]
          ["--tk-escape" t.cyan]
          ["--tk-number" t.warn]
          ["--tk-constant" t.warn]
          ["--tk-type" t.cyan]
          ["--tk-tag" t.err]
          ["--tk-heading" t.accentInk]
          ["--tk-link" t.info]
          ["--tk-operator" t.accentInk]
          ["--tk-punct" t.t2]
          ["--omp-accent" t.accentInk]
          ["--omp-mdHeading" t.accentInk]
          ["--omp-mdLink" t.info]
          ["--omp-mdCode" t.cyan]
          ["--omp-mdListBullet" t.accent]
          ["--omp-toolDiffAdded" t.ok]
          ["--omp-toolDiffRemoved" t.err]
        ];
      }
      {
        select = "html.lay-dock";
        set = [
          ["--dock-ink" t.capsule]
          ["--dock-fg" t.capsuleFg]
          ["--dock-rim" t.capsuleRim]
          ["--dock-shadow" t.capsuleShadow]
        ];
      }
    ]);

  tomoeThemes = lib.genAttrs (builtins.attrNames schemes) mkTomoeTheme;
  ternThemes = lib.genAttrs (builtins.attrNames schemes) mkTernTheme;

  targets = {
    "discord-colors.css" = [".config/Vencord/themes/palette.css" ".config/vesktop/themes/palette.css"];
    "foot-colors.ini" = [".cache/theme/foot.ini"];
    "gtk-colors.css" = [".cache/theme/gtk.css"];
    "monstar-theme" = [".cache/theme/monstar"];
    "tomoe-theme.css" = [".config/tomoe/theme.css"];
  };

  render = scheme: text: let
    values = scheme.colors // scheme.special;
    hex = lib.removePrefix "#";
    channel = offset: value: toString (lib.fromHexString (builtins.substring offset 2 (hex value)));
    filters = {
      strip = hex;
      red = channel 0;
      green = channel 2;
      blue = channel 4;
    };
    fill = part:
      if builtins.isString part
      then part
      else let
        filter = builtins.elemAt part 2;
      in
        (
          if filter == null
          then lib.id
          else filters.${filter}
        )
        values.${builtins.elemAt part 0};
  in
    lib.concatMapStrings fill (builtins.split "[{][{] *([a-z0-9]+) *([|] *([a-z]+))? *[}][}]" text);

  templates = {
    "discord-colors.css" = generators.sourceFile "discord-colors.css" (generators.cssSource [
      {
        select = ":root";
        set = [
          ["--base-red" "{{ color1 }} !important"]
          ["--base-green" "{{ color2 }} !important"]
          ["--base-blue" "{{ color4 }} !important"]
          ["--base-yellow" "{{ color3 }} !important"]
          ["--base-purple" "{{ color5 }} !important"]
          ["--text-0" "{{ foreground }} !important"]
          ["--text-1" "{{ color15 }} !important"]
          ["--text-2" "{{ color7 }} !important"]
          ["--text-3" "color-mix(in srgb, {{ color7 }} 85%, {{ background }}) !important"]
          ["--text-4" "color-mix(in srgb, {{ color7 }} 60%, {{ background }}) !important"]
          ["--text-5" "color-mix(in srgb, {{ color7 }} 40%, {{ background }}) !important"]
          ["--bg-1" "color-mix(in srgb, {{ color8 }} 20%, {{ background }}) !important"]
          ["--bg-2" "color-mix(in srgb, {{ color8 }} 14%, {{ background }}) !important"]
          ["--bg-3" "color-mix(in srgb, {{ color8 }} 8%, {{ background }}) !important"]
          ["--bg-4" "{{ background }} !important"]
          ["--hover" "color-mix(in srgb, {{ color8 }} 10%, transparent) !important"]
          ["--active" "color-mix(in srgb, {{ color8 }} 20%, transparent) !important"]
          ["--active-2" "color-mix(in srgb, {{ color8 }} 30%, transparent) !important"]
          ["--message-hover" "var(--hover) !important"]
          ["--red-1" "{{ color9 }} !important"]
          ["--red-2" "{{ color1 }} !important"]
          ["--red-3" "{{ color1 }} !important"]
          ["--red-4" "{{ color1 }} !important"]
          ["--red-5" "{{ color1 }} !important"]
          ["--green-1" "{{ color10 }} !important"]
          ["--green-2" "{{ color2 }} !important"]
          ["--green-3" "{{ color2 }} !important"]
          ["--green-4" "{{ color2 }} !important"]
          ["--green-5" "{{ color2 }} !important"]
          ["--blue-1" "{{ color12 }} !important"]
          ["--blue-2" "{{ color4 }} !important"]
          ["--blue-3" "{{ color4 }} !important"]
          ["--blue-4" "{{ color4 }} !important"]
          ["--blue-5" "{{ color4 }} !important"]
          ["--yellow-1" "{{ color11 }} !important"]
          ["--yellow-2" "{{ color3 }} !important"]
          ["--yellow-3" "{{ color3 }} !important"]
          ["--yellow-4" "{{ color3 }} !important"]
          ["--yellow-5" "{{ color3 }} !important"]
          ["--purple-1" "{{ color13 }} !important"]
          ["--purple-2" "{{ color5 }} !important"]
          ["--purple-3" "{{ color5 }} !important"]
          ["--purple-4" "{{ color5 }} !important"]
          ["--purple-5" "{{ color5 }} !important"]
          ["--accent-1" "var(--purple-1) !important"]
          ["--accent-2" "var(--purple-2) !important"]
          ["--accent-3" "var(--purple-3) !important"]
          ["--accent-4" "var(--purple-4) !important"]
          ["--accent-5" "var(--purple-5) !important"]
          ["--accent-new" "var(--red-2) !important"]
          ["--online" "var(--green-2) !important"]
          ["--dnd" "var(--red-2) !important"]
          ["--idle" "var(--yellow-2) !important"]
          ["--streaming" "var(--purple-2) !important"]
          ["--offline" "var(--text-4) !important"]
          ["--border-light" "var(--text-5) !important"]
          ["--border" "var(--text-5) !important"]
          ["--border-hover" "var(--purple-2) !important"]
          ["--button-border" "color-mix(in srgb, {{ foreground }} 10%, transparent) !important"]
          ["--mention" "linear-gradient(to right, color-mix(in srgb, var(--accent-2) 10%, transparent) 40%, transparent) !important"]
          ["--mention-hover" "linear-gradient(to right, color-mix(in srgb, var(--accent-2) 5%, transparent) 40%, transparent) !important"]
          ["--reply" "linear-gradient(to right, color-mix(in srgb, var(--text-3) 10%, transparent) 40%, transparent) !important"]
          ["--reply-hover" "linear-gradient(to right, color-mix(in srgb, var(--text-3) 5%, transparent) 40%, transparent) !important"]
        ];
      }
      {
        select = "body, .theme-dark:not(.custom-user-profile-theme), .theme-light:not(.custom-user-profile-theme)";
        set = [
          ["--activity-card-background" "var(--bg-3) !important"]
          ["--background-accent" "var(--bg-2) !important"]
          ["--background-floating" "var(--bg-3) !important"]
          ["--background-nested-floating" "var(--bg-4) !important"]
          ["--background-mentioned" "var(--mention) !important"]
          ["--background-mentioned-hover" "var(--mention-hover) !important"]
          ["--background-message-highlight" "var(--reply) !important"]
          ["--background-message-highlight-hover" "var(--reply-hover) !important"]
          ["--background-message-hover" "var(--message-hover) !important"]
          ["--background-primary" "var(--bg-4) !important"]
          ["--background-secondary" "var(--bg-3) !important"]
          ["--background-secondary-alt" "var(--bg-3) !important"]
          ["--background-tertiary" "var(--bg-4) !important"]
          ["--bg-base-primary" "var(--bg-4) !important"]
          ["--bg-base-secondary" "var(--bg-4) !important"]
          ["--bg-base-tertiary" "var(--bg-3) !important"]
          ["--background-base-low" "var(--bg-4) !important"]
          ["--background-base-lower" "var(--bg-4) !important"]
          ["--background-base-lowest" "var(--bg-4) !important"]
          ["--background-mod-subtle" "var(--hover) !important"]
          ["--background-mod-normal" "var(--active) !important"]
          ["--background-mod-strong" "var(--active-2) !important"]
          ["--background-modifier-accent" "var(--hover) !important"]
          ["--background-modifier-active" "var(--active) !important"]
          ["--background-modifier-hover" "var(--hover) !important"]
          ["--background-modifier-selected" "var(--active) !important"]
          ["--background-surface-high" "var(--bg-3) !important"]
          ["--background-surface-higher" "var(--bg-3) !important"]
          ["--background-surface-highest" "var(--bg-3) !important"]
          ["--bg-surface-overlay" "var(--bg-4) !important"]
          ["--bg-surface-raised" "var(--bg-3) !important"]
          ["--text-brand" "var(--accent-1) !important"]
          ["--text-danger" "var(--red-1) !important"]
          ["--text-link" "var(--accent-1) !important"]
          ["--text-low-contrast" "var(--text-4) !important"]
          ["--text-muted" "var(--text-5) !important"]
          ["--text-muted-on-default" "var(--text-4) !important"]
          ["--text-normal" "var(--text-3) !important"]
          ["--text-positive" "var(--green-1) !important"]
          ["--text-primary" "var(--text-3) !important"]
          ["--text-secondary" "var(--text-4) !important"]
          ["--text-tertiary" "var(--text-4) !important"]
          ["--text-warning" "var(--yellow-1) !important"]
          ["--text-default" "var(--text-3) !important"]
          ["--border-faint" "var(--border-light) !important"]
          ["--border-subtle" "var(--border) !important"]
          ["--border-normal" "var(--border) !important"]
          ["--border-strong" "var(--border) !important"]
          ["--input-border" "var(--border) !important"]
          ["--status-danger" "var(--red-2) !important"]
          ["--status-dnd" "var(--dnd) !important"]
          ["--status-idle" "var(--idle) !important"]
          ["--status-offline" "var(--offline) !important"]
          ["--status-online" "var(--online) !important"]
          ["--status-positive" "var(--green-2) !important"]
          ["--status-speaking" "var(--green-2) !important"]
          ["--status-warning" "var(--yellow-2) !important"]
          ["--interactive-normal" "var(--text-4) !important"]
          ["--interactive-hover" "var(--text-3) !important"]
          ["--interactive-active" "var(--text-3) !important"]
          ["--interactive-muted" "var(--text-5) !important"]
          ["--bg-brand" "var(--accent-2) !important"]
          ["--brand-360" "var(--accent-2) !important"]
          ["--brand-500" "var(--accent-2) !important"]
          ["--blurple-50" "var(--accent-2) !important"]
          ["--mention-foreground" "var(--accent-1) !important"]
          ["--mention-background" "color-mix(in srgb, var(--accent-2) 10%, transparent) !important"]
          ["--input-background" "var(--bg-3) !important"]
          ["--channel-text-area-placeholder" "var(--text-5) !important"]
          ["--deprecated-text-input-bg" "var(--bg-3) !important"]
          ["--deprecated-text-input-border" "var(--border-light) !important"]
          ["--modal-background" "var(--bg-4) !important"]
          ["--modal-footer-background" "var(--bg-4) !important"]
          ["--scrollbar-auto-thumb" "var(--bg-3) !important"]
          ["--scrollbar-auto-track" "transparent !important"]
          ["--scrollbar-thin-thumb" "var(--bg-3) !important"]
          ["--scrollbar-thin-track" "transparent !important"]
          ["--chat-background-default" "var(--bg-3) !important"]
          ["--chat-text-muted" "var(--text-5) !important"]
          ["--white" "var(--text-0) !important"]
          ["--white-500" "var(--text-0) !important"]
          ["--background-code" "var(--bg-3) !important"]
          ["--card-primary-bg" "var(--bg-3) !important"]
          ["--card-secondary-bg" "var(--bg-2) !important"]
        ];
      }
    ]);
    "foot-colors.ini" = ./templates/foot-colors.ini;
    "gtk-colors.css" = generators.sourceFile "gtk-colors.css" (generators.cssSource [
      {
        at = "@define-color color0 {{ color0 }}";
      }
      {
        at = "@define-color color1 {{ color1 }}";
      }
      {
        at = "@define-color color2 {{ color2 }}";
      }
      {
        at = "@define-color color3 {{ color3 }}";
      }
      {
        at = "@define-color color4 {{ color4 }}";
      }
      {
        at = "@define-color color5 {{ color5 }}";
      }
      {
        at = "@define-color color6 {{ color6 }}";
      }
      {
        at = "@define-color color7 {{ color7 }}";
      }
      {
        at = "@define-color color8 {{ color8 }}";
      }
      {
        at = "@define-color color9 {{ color9 }}";
      }
      {
        at = "@define-color color10 {{ color10 }}";
      }
      {
        at = "@define-color color11 {{ color11 }}";
      }
      {
        at = "@define-color color12 {{ color12 }}";
      }
      {
        at = "@define-color color13 {{ color13 }}";
      }
      {
        at = "@define-color color14 {{ color14 }}";
      }
      {
        at = "@define-color color15 {{ color15 }}";
      }
      {
        at = "@define-color background {{ background }}";
      }
      {
        at = "@define-color foreground {{ foreground }}";
      }
      {
        at = "@define-color cursor {{ cursor }}";
      }
      {
        at = "@define-color accent {{ cursor }}";
      }
      {
        at = "@define-color bg {{ background }}";
      }
      {
        at = "@define-color fg {{ foreground }}";
      }
      {
        at = "@define-color black {{ color0 }}";
      }
      {
        at = "@define-color red {{ color1 }}";
      }
      {
        at = "@define-color green {{ color2 }}";
      }
      {
        at = "@define-color yellow {{ color3 }}";
      }
      {
        at = "@define-color blue {{ color4 }}";
      }
      {
        at = "@define-color magenta {{ color5 }}";
      }
      {
        at = "@define-color cyan {{ color6 }}";
      }
      {
        at = "@define-color white {{ color7 }}";
      }
      {
        at = "@define-color bright_black {{ color8 }}";
      }
      {
        at = "@define-color bright_red {{ color9 }}";
      }
      {
        at = "@define-color bright_green {{ color10 }}";
      }
      {
        at = "@define-color bright_yellow {{ color11 }}";
      }
      {
        at = "@define-color bright_blue {{ color12 }}";
      }
      {
        at = "@define-color bright_magenta {{ color13 }}";
      }
      {
        at = "@define-color bright_cyan {{ color14 }}";
      }
      {
        at = "@define-color bright_white {{ color15 }}";
      }
    ]);
    "monstar-theme" = ./templates/monstar-theme;
    "osc.sh" = generators.sourceFile "osc.sh" (generators.shell.render (({sq, ...}: [
        ["printf" (sq "\\033]10;{{ foreground }}\\007")]
        ["printf" (sq "\\033]11;{{ background }}\\007")]
        ["printf" (sq "\\033]12;{{ cursor }}\\007")]
        ["printf" (sq "\\033]4;0;{{ color0 }}\\007")]
        ["printf" (sq "\\033]4;1;{{ color1 }}\\007")]
        ["printf" (sq "\\033]4;2;{{ color2 }}\\007")]
        ["printf" (sq "\\033]4;3;{{ color3 }}\\007")]
        ["printf" (sq "\\033]4;4;{{ color4 }}\\007")]
        ["printf" (sq "\\033]4;5;{{ color5 }}\\007")]
        ["printf" (sq "\\033]4;6;{{ color6 }}\\007")]
        ["printf" (sq "\\033]4;7;{{ color7 }}\\007")]
        ["printf" (sq "\\033]4;8;{{ color8 }}\\007")]
        ["printf" (sq "\\033]4;9;{{ color9 }}\\007")]
        ["printf" (sq "\\033]4;10;{{ color10 }}\\007")]
        ["printf" (sq "\\033]4;11;{{ color11 }}\\007")]
        ["printf" (sq "\\033]4;12;{{ color12 }}\\007")]
        ["printf" (sq "\\033]4;13;{{ color13 }}\\007")]
        ["printf" (sq "\\033]4;14;{{ color14 }}\\007")]
        ["printf" (sq "\\033]4;15;{{ color15 }}\\007")]
      ])
      generators.shell));
  };

  themes = pkgs.linkFarm "themes" (lib.concatLists (lib.mapAttrsToList (name: scheme:
      lib.mapAttrsToList (template: file: {
        name = "${name}/${template}";
        path = pkgs.writeText "${name}-${template}" (render scheme (builtins.readFile file));
      })
      templates
      ++ [
        {
          name = "${name}/tomoe-theme.css";
          path = tomoeThemes.${name};
        }
      ])
    schemes));

  gtkThemes = {
    dark = "Adwaita-dark";
    light = "Adwaita";
  };

  adwaitaDark = pkgs.writeTextDir "share/themes/Adwaita-dark/gtk-3.0/gtk.css" ''
    @import url("resource:///org/gtk/libgtk/theme/Adwaita/gtk-contained-dark.css");
  '';

  theme = pkgs.writeShellApplication {
    name = "theme";
    runtimeInputs = [pkgs.coreutils pkgs.dconf];
    text = ''
      case "''${1:-}" in
        ${lib.concatMapStringsSep "\n  "
        (name: "${name}) gtk=${gtkThemes.${name}}; cursor=(${config.user.appearance.applyCursor name}) ;;")
        (builtins.attrNames schemes)}
        *)
          echo "usage: theme <${lib.concatStringsSep "|" (builtins.attrNames schemes)}>" >&2
          exit 1
          ;;
      esac
      dir=${themes}/$1

      place() {
        mkdir -p "$(dirname "$2")"
        install -m 644 "$1" "$2.new"
        mv -f "$2.new" "$2"
      }
      ${lib.concatStrings (lib.mapAttrsToList (template: paths:
          lib.concatMapStrings (path: ''
            place "$dir/${template}" "$HOME/${path}"
          '')
          paths)
        targets)}
      osc=$(${pkgs.runtimeShell} "$dir/osc.sh")
      for tty in /dev/pts/[0-9]*; do
        if [ -O "$tty" ] && [ -w "$tty" ]; then
          printf '%s' "$osc" 2>/dev/null >"$tty" || :
        fi
      done

      if [ -z "''${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
        bus="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/tomoe.tomoe-0.bus"
        if [ -S "$bus" ]; then
          export DBUS_SESSION_BUS_ADDRESS="unix:path=$bus"
        fi
      fi
      dconf write /org/gnome/desktop/interface/color-scheme "'prefer-$1'"
      dconf write /org/gnome/desktop/interface/gtk-theme "'$gtk'"
      "''${cursor[@]}"
    '';
  };
in {
  options.user.theme.apply = lib.mkOption {
    type = lib.types.functionTo lib.types.str;
    readOnly = true;
    default = name:
      if schemes ? ${name}
      then "${lib.getExe theme} ${name}"
      else throw "theme: no colour scheme named ${name}; there is light and dark";
    description = "The shell command that applies the light or dark colour scheme to every themed program at once, sets the desktop colour-scheme and GTK theme that portal-aware and GTK3 apps follow live, and points the session cursor at the light or dark variant.";
  };

  config = {
    environment.systemPackages = [theme pkgs.dconf adwaitaDark];
    user.files =
      lib.mapAttrs' (mode: file:
        lib.nameValuePair ".config/tomoe/theme-${mode}.css" {
          source = file;
        })
      tomoeThemes
      // lib.mapAttrs' (mode: file:
        lib.nameValuePair ".config/tern/themes/finix-${mode}.css" {
          type = "copy";
          clobber = true;
          force = true;
          permissions = "0644";
          source = file;
        })
      ternThemes;
  };
}
