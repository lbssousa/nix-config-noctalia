--!nonstrict
-- Google Antigravity (the `agy` CLI and the Antigravity apps share one quota).
--
-- Local patch (nix-config-noctalia) for antigravity-cli >= 1.6 and accounts
-- routed to Google's AICode backend:
--   1. Primary source is `agy usage --json` (run through `env` with
--      AGY_CLI_DISABLE_AUTO_UPDATE=true so it never launches the updater).
--      `agy` reads its own unified keyring session, renews expired tokens
--      itself and prints the real weekly/5h groups. It does not send a prompt
--      and consumes zero model tokens. The HTTP retrieveUserQuotaSummary
--      endpoint on AICode-routed accounts returns 32 per-model buckets with no
--      window/resetTime (and remainingFraction stuck at 1), which is why the
--      CLI is preferred.
--   2. Fallback (when `agy` is absent or `agy usage` fails) is the original
--      HTTP query, reading the session from Secret Service under either
--      `service gemini username antigravity-unified` (agy >= 1.6 unified auth)
--      or `service gemini username antigravity` (legacy go-keyring), or
--      ~/.gemini/antigravity-cli/antigravity-oauth-token. If the session is
--      expired it asks `agy models` to renew it (lib/renew: at most once per
--      10 minutes, 30s timeout), then reads the credentials again.
-- Everything is read-only on Headroom's side: it never spends a refresh token
-- itself.

local provider = require("../../lib/provider.luau")
local model = require("../../lib/model.luau")
local time = require("../../lib/time.luau")
local jwt = require("../../lib/jwt.luau")
local renew = require("../../lib/renew.luau")

local E = model.ErrorCode

local CODE_ASSIST_URL = "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"
local CLIENT_METADATA = '{"metadata":{"ideType":"ANTIGRAVITY","platform":"PLATFORM_UNSPECIFIED","pluginType":"GEMINI"}}'
-- The plan changes rarely; ask for it at most this often.
local PLAN_TTL = 6 * 3600
-- Antigravity's live consumer quota lives on daily-cloudcode-pa; cloudcode-pa
-- returns untouched 100% buckets for consumer accounts.
local QUOTA_URL = "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary"
-- A versioned Antigravity Hub UA is required; bare "antigravity" omits Gemini
-- groups and only returns 3p (Claude & GPT) buckets.
local QUOTA_USER_AGENT = "antigravity/hub/2.24.0 (aidev_client; os_type=linux; arch=amd64; cl=1000335682)"
local SESSION_SECONDS = model.SESSION_SECONDS
local WEEK_SECONDS = model.WEEK_SECONDS

-- agy 1.6+ unified auth saves service=gemini, username=antigravity-unified;
-- older versions used username=antigravity.
local KEYRING_LOOKUPS = {
  { "secret-tool", "lookup", "service", "gemini", "username", "antigravity-unified" },
  { "secret-tool", "lookup", "service", "gemini", "username", "antigravity" },
}
local TOKEN_FILE = "~/.gemini/antigravity-cli/antigravity-oauth-token"
local CLI_SETTINGS = "~/.gemini/antigravity-cli/settings.json"
local LOCAL_AGY = "~/.local/bin/agy"
local USAGE_TIMEOUT_MS = 30000

-- Module state lives as long as the service.
local renewSession = renew.new(600, 30000)
-- A lookup that times out may be waiting on a locked keyring's unlock prompt,
-- and one that fails may be a prompt the user dismissed; asking again would
-- raise it on every refresh. So after either the keyring rests and only the
-- token file is read: KEYRING_REST after a timeout, KEYRING_MISS_REST after a
-- failure (which is also how "not signed in yet" looks, so not for long).
local KEYRING_REST = 30 * 60
local KEYRING_MISS_REST = 5 * 60
local keyringRestUntil = -math.huge
-- The plan name, for the token it was read with: another sign-in asks again.
local planCache: { value: string?, at: number, auth: string? } = { value = nil, at = -math.huge, auth = nil }

type Session = { accessToken: string, expiry: any }

local function decodeObject(ctx, raw: any): any?
  if type(raw) ~= "string" then
    return nil
  end
  local data = ctx.decodeJson(raw)
  if type(data) == "table" then
    return data
  end
  -- Tolerate non-JSON lines around the JSON document on stdout.
  local first = raw:find("{", 1, true)
  local last = raw:match("^.*()}") -- last "}"
  if first and last and last > first then
    data = ctx.decodeJson(raw:sub(first, last))
    if type(data) == "table" then
      return data
    end
  end
  return nil
end

-- Accepts go-keyring's "go-keyring-base64:" wrapper, a { token = {...} }
-- envelope or a flat token object, with snake_case or camelCase keys.
local function parseSession(raw: string?, ctx): Session?
  if type(raw) ~= "string" then
    return nil
  end
  raw = raw:match("^%s*(.-)%s*$")
  local wrapped = raw:match("^go%-keyring%-base64:(.*)$")
  if wrapped then
    raw = jwt.base64Decode(wrapped)
    if raw == nil then
      return nil
    end
  end
  local data = decodeObject(ctx, raw)
  if type(data) ~= "table" then
    return nil
  end
  local token = if type(data.token) == "table" then data.token else data
  local access = token.access_token or token.accessToken
  if type(access) ~= "string" or access == "" then
    return nil
  end
  return { accessToken = access, expiry = token.expiry or token.expires_at or token.expiresAt }
end

local function isFresh(session: Session?, now: number): boolean
  return session ~= nil and not time.isExpired(session.expiry, now)
end

local function readSession(ctx, done: (Session?) -> ())
  local function fromFile(): Session?
    local path = ctx.expandPath(TOKEN_FILE)
    if not ctx.fileExists(path) then
      return nil
    end
    return parseSession(ctx.readFile(path), ctx)
  end
  local function finish(session: Session?)
    -- agy can update the file without changing the keyring. A copy of the
    -- same token with no usable expiry doesn't undo a known expiration.
    local file = fromFile()
    if session and file and file.accessToken == session.accessToken and time.toUnix(file.expiry) == nil then
      file = nil
    end
    done(file or session)
  end
  if not ctx.which("secret-tool") or ctx.now() < keyringRestUntil then
    done(fromFile())
    return
  end

  local found: Session? = nil
  local function step(index: number)
    if index > #KEYRING_LOOKUPS then
      if found == nil then
        keyringRestUntil = ctx.now() + KEYRING_MISS_REST
      end
      finish(found)
      return
    end
    ctx.run(KEYRING_LOOKUPS[index], 5000, function(result)
      if result == nil then
        -- Timed out (likely a locked keyring's prompt): don't raise another.
        keyringRestUntil = ctx.now() + KEYRING_REST
        finish(found)
        return
      end
      if result.exitCode == 0 then
        local session = parseSession(result.stdout, ctx)
        if isFresh(session, ctx.now()) then
          done(session)
          return
        end
        found = found or session
      end
      step(index + 1)
    end)
  end
  step(1)
end

local function agyCommand(ctx): string?
  return renew.findCommand(ctx, "agy", { LOCAL_AGY })
end

-- Asks agy to renew its own session; done(true) when it ran successfully.
-- `env` sets one variable for this run only: agy otherwise may launch its
-- background updater.
local function renewWithAgy(ctx, done: (boolean) -> ())
  local agy = agyCommand(ctx)
  if agy == nil then
    done(false)
    return
  end
  renewSession(ctx, { "env", "AGY_CLI_DISABLE_AUTO_UPDATE=true", agy, "models" }, done)
end

local function isThirdPartyGroup(name: string): boolean
  return name:find("Claude", 1, true) ~= nil or name:find("GPT", 1, true) ~= nil
end

local function groupMatchesFilter(name: any, filter: string): boolean
  if filter == "all" then
    return true
  end
  local s = if type(name) == "string" then name else ""
  if filter == "gemini" then
    return s:find("Gemini", 1, true) ~= nil and not isThirdPartyGroup(s)
  elseif filter == "claude_gpt" then
    return isThirdPartyGroup(s)
  end
  return true
end

local function groupLabel(name: any): string
  name = if type(name) == "string" then name else ""
  if name:lower() == "gemini models" then
    return "Gemini"
  elseif isThirdPartyGroup(name) then
    return "Claude & GPT"
  end
  return name
end

-- Accepts both `agy usage --json` (command.data.groups, snake_case bucket
-- fields) and retrieveUserQuotaSummary (groups or response.groups, camelCase).
-- The API reports what is left; every other provider reports what is spent,
-- so it is inverted here.
local function parse(data, ctx): (model.Snapshot?, model.ProviderError?)
  if type(data) ~= "table" then
    return nil, model.err(E.Parse, "not an object")
  end
  if type(data.status) == "string" and data.status ~= "SUCCESS" then
    return nil, model.err(E.Server, `agy usage status {data.status}`)
  end

  local groups = nil
  if type(data.command) == "table" and type(data.command.data) == "table" and type(data.command.data.groups) == "table" then
    groups = data.command.data.groups
  elseif type(data.groups) == "table" then
    groups = data.groups
  elseif type(data.response) == "table" and type(data.response.groups) == "table" then
    groups = data.response.groups
  elseif type(data.data) == "table" and type(data.data.groups) == "table" then
    groups = data.data.groups
  end
  if type(groups) ~= "table" then
    return nil, model.err(E.Parse, "no quota groups")
  end

  local filter = if ctx and ctx.config then ctx.config("antigravity_models", "all") else "all"
  local windows = {}
  local validBuckets = 0
  for _, group in groups do
    local name = group.name or group.displayName
    local matches = groupMatchesFilter(name, filter)
    local label = groupLabel(name)
    for _, bucket in (if type(group.buckets) == "table" then group.buckets else {}) do
      local remainingRaw = if bucket.remaining_fraction ~= nil then bucket.remaining_fraction else bucket.remainingFraction
      local remaining = tonumber(remainingRaw)
      local id = tostring(bucket.bucketId or bucket.id or "")
      local cadence = bucket.window
      local weekly = cadence == "weekly" or id:sub(-6) == "weekly"
      local session = cadence == "5h" or id:sub(-2) == "5h"
      -- A missing fraction is unknown usage, not 0%: skip it rather than reassure.
      if remaining == nil or remaining ~= remaining or remaining < 0 or remaining > 1 or not (weekly or session) then
        continue
      end
      validBuckets += 1
      if not matches then
        continue
      end
      local kind = if weekly then "weekly" else "session"
      local resetTime = if bucket.resetTime ~= nil then bucket.resetTime else bucket.reset_time
      table.insert(windows, model.window({
        id = if id ~= "" then id else `{label}:{kind}`,
        kind = kind,
        label = `{label} · {ctx.tr(`window.{kind}`)}`,
        usedPercent = (1 - remaining) * 100,
        resetsAt = time.parseIso8601(resetTime),
        periodSeconds = if weekly then WEEK_SECONDS else SESSION_SECONDS,
      }))
    end
  end
  if validBuckets == 0 then
    return nil, model.err(E.Parse, "no usable quota buckets")
  end
  return model.snapshot({ plan = nil, windows = windows, notes = {}, fetchedAt = ctx.now() }), nil
end

-- "Google AI Pro" from loadCodeAssist; paidTier wins over currentTier, which
-- reads "free-tier" even for paid Google AI accounts.
local function planFrom(data): string?
  for _, key in { "paidTier", "currentTier" } do
    local tier = data[key]
    if type(tier) == "table" and type(tier.name) == "string" and tier.name ~= "" then
      return tier.name
    end
  end
  return nil
end

-- Best effort: a failure leaves the plan unknown and never fails the fetch.
local function withPlan(ctx, headers, done: (string?) -> ())
  local auth = headers["Authorization"]
  if planCache.auth == auth and ctx.now() - planCache.at < PLAN_TTL then
    done(planCache.value)
    return
  end
  ctx.postJson(CODE_ASSIST_URL, headers, CLIENT_METADATA, function(data, err)
    if err == nil then
      planCache = { value = planFrom(data), at = ctx.now(), auth = auth }
    end
    done(if planCache.auth == auth then planCache.value else nil)
  end)
end

-- Google answers 403 SUBSCRIPTION_REQUIRED when the account's plan has no
-- Antigravity quota: a plan problem, not a sign-in problem.
local function classify(status: number, body: string): string?
  if status == 403 and string.find(body, "SUBSCRIPTION_REQUIRED", 1, true) then
    return E.NoPlan
  end
  return nil
end

local function queryHttp(ctx, session: Session, done)
  local headers = {
    ["Authorization"] = `Bearer {session.accessToken}`,
    ["User-Agent"] = QUOTA_USER_AGENT,
  }
  ctx.postJson(QUOTA_URL, headers, "{}", function(data, err)
    if err then
      done(nil, err)
      return
    end
    local snapshot, parseErr = parse(data, ctx)
    if snapshot == nil then
      done(nil, parseErr)
      return
    end
    withPlan(ctx, headers, function(plan)
      snapshot.plan = plan
      done(snapshot, nil)
    end)
  end, classify)
end

local function fetchHttp(ctx, done)
  readSession(ctx, function(session)
    if session == nil then
      done(nil, model.err(E.NotConfigured))
    elseif isFresh(session, ctx.now()) then
      queryHttp(ctx, session, done)
    else
      renewWithAgy(ctx, function(renewed)
        if not renewed then
          done(nil, model.err(E.Expired))
          return
        end
        readSession(ctx, function(again)
          if isFresh(again, ctx.now()) then
            queryHttp(ctx, again, done)
          else
            done(nil, model.err(E.Expired))
          end
        end)
      end)
    end
  end)
end

-- Primary path: `agy usage --json`. agy authenticates with its own unified
-- session (and renews it when expired), so no token handling is needed here.
local function queryWithAgy(ctx, agy: string, done)
  local argv = { "env", "AGY_CLI_DISABLE_AUTO_UPDATE=true", agy, "usage", "--json" }
  ctx.run(argv, USAGE_TIMEOUT_MS, function(result)
    if result == nil then
      done(nil, model.err(E.Network, "agy usage timed out"))
      return
    end
    if result.exitCode ~= 0 then
      done(nil, model.err(E.Expired, `agy usage exited {result.exitCode}`))
      return
    end
    local data = decodeObject(ctx, result.stdout)
    if data == nil then
      done(nil, model.err(E.Parse, "agy usage did not print JSON"))
      return
    end
    local snapshot, err = parse(data, ctx)
    done(snapshot, err)
  end)
end

return provider.define({
  id = "antigravity",
  name = "Antigravity",
  brand = {
    logo = "providers/antigravity/logo.svg",
  },

  isConfigured = function(ctx)
    return ctx.fileExists(ctx.expandPath(CLI_SETTINGS))
      or ctx.fileExists(ctx.expandPath(TOKEN_FILE))
      or agyCommand(ctx) ~= nil
  end,

  signInHint = function(ctx)
    return ctx.tr("providers.antigravity.hint")
  end,

  fetch = function(ctx, done)
    local agy = agyCommand(ctx)
    if agy == nil then
      fetchHttp(ctx, done)
      return
    end
    queryWithAgy(ctx, agy, function(snapshot, usageErr)
      if snapshot ~= nil then
        done(snapshot, nil)
        return
      end
      fetchHttp(ctx, function(httpSnapshot, httpErr)
        if httpSnapshot ~= nil then
          done(httpSnapshot, nil)
          return
        end
        -- Prefer a concrete HTTP failure (auth, rate limit, network, parse).
        -- Only when HTTP found no session at all (NotConfigured) report the
        -- CLI failure as expired rather than not_configured, so an installed
        -- but signed-out `agy` shows its sign-in card instead of vanishing.
        if httpErr ~= nil and httpErr.code ~= E.NotConfigured then
          done(nil, httpErr)
        else
          done(nil, usageErr or httpErr)
        end
      end)
    end)
  end,

  parse = parse,
})
