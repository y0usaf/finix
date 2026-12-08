{
  user = {
    dev.ompBoxCursor.bots = ["CU-Bot"];
    files.".local/state/omp-bot/bots/CU-Bot/config.yml".value.retry.fallbackChains."cursor/gemini-4-neon" = ["vercel-ai-gateway/google/gemini-4-neon"];
  };
}
