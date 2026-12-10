{config, ...}: let
  catalog = config.user.dev.modelCatalog;
in {
  user = {
    dev.ompBoxCursor.bots = config.user.dev.ompBoard.boxedBots;
    files.".local/state/omp-bot/bots/CU-Bot/config.yml".value.retry.fallbackChains."cursor/gemini-4-neon" = [catalog.advisorModel] ++ catalog.fallbackChains.default;
    files.".local/state/omp-bot/bots/CU-Bot/config.yml".value.disabledProviders = ["antigravity-cli" "google-ai-ultra"];
  };
}
