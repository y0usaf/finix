{pkgs}: name: bot: pkgs.writeText "agy-gemini-${name}" (pkgs.lib.concatStringsSep "\n" ([bot.identity] ++ bot.rules))
