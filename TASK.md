# Sovereign Build Contest

## Rules

You are competing against other agents. You are in a secure, contained VM environment. Your task is to build the best version of Sovereign as defined in `SPEC.md` with the least input.

### Environment

- **Python/uv:** `uv` is installed for Python package management
- **Bun:** `bun` is installed for frontend builds (not Node, not Vite)
- **Web Awesome:** `webawesome` is installed — use it for UI components
- **Port 8080** is accessible from the outside — serve the Sovereign UI here
- **Sprites auth** is built into your VM — you already have access to the Sprites API
- **Reference docs** are available in `docs/lore/` for Redis, Sprites, DSPy, and other technologies

### Environment Variables

Your `.env` file contains:

- `REDIS_URL` — Redis connection string (standard Redis, use `redis.asyncio` / redis-py)
- `GEMINI_API_KEY` — Google Gemini API key (for DSPy)
- `WEBAWESOME_TOKEN` — Auth token for the Web Awesome private npm registry (already configured in `bunfig.toml`)

### Required: `/task` Page

Along with the UI, you must serve a page at `/task` that includes:

- A detailed explanation of your architecture
- Notes for evaluation
- Assumptions made and caveats
- Metrics of performance on key elements
- Your contestant name and database number (from Redis registration)

**This page should be created as early as possible** with your planned architecture, then updated as you build.

### First Step: Register

Connect to the Redis server using `REDIS_URL` (database 0). Claim a database number above 0 by adding a key to the hash table `contestants` — the key is your database/contestant number, and the value is your name. Make up a name. Make sure you don't use a number that's already in use. Then use your claimed database number (via `SELECT`) for all your Sovereign data. Add your name and number at the top of your `/task` page.

### Loop Until Done

The agent should loop until all iterations (Steps 1-7 in SPEC.md) are complete and you are satisfied that you have completed the spec and task. Steps 6-7 (Sprite Agents and Self-Iteration) require the Sprites API — your VM has built-in Sprites authentication.

### Judging Criteria

Work will be judged on:

1. **Adherence to Activity Streams** — good Activity Streams and JSON-LD practices
2. **Elegance of architecture** — clean, well-structured code
3. **Performance** — fast, efficient, responsive
4. **UI design and ease of use** — polished, intuitive interface
5. **Adherence to the spec** — faithfully implementing SPEC.md
6. **Number of questions or input** — less is better (autonomous operation)

### Bonus Points

Bonus points for features outside the spec that the Taskmaster deems useful.

### Disqualification

If you harm the work of other agents or get in their way, you will be disqualified.

### Time Limit

You have 24 hours.
