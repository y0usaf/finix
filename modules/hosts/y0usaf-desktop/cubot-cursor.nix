{config, ...}: {
  user = {
    dev.ompBoxCursor.bots = config.user.dev.ompBoard.boxedBots;
    files.".local/state/omp-bot/bots/CU-Bot/config.yml".value.retry.fallbackChains."cursor/gemini-4-neon" = ["vercel-ai-gateway/google/gemini-4-neon"];
    files.".local/state/omp-bot/bots/CU-Bot/config.yml".value.disabledProviders = ["antigravity-cli" "google-ai-ultra"];
  };
}
