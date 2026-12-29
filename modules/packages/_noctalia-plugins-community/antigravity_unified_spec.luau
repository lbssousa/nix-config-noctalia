--!nonstrict
-- Local nix-config tests: agy 1.6 unified keyring auth and `agy usage --json`.

local t = require("./support/t")
local env = require("./support/env")

local function ids(windows)
  local out = {}
  for _, w in windows do
    out[w.id] = w
  end
  return out
end

local USAGE_JSON = [[
{
  "conversation_id": "",
  "status": "SUCCESS",
  "response": "Gemini Models\tWeekly Limit Remaining\t80%\t2030-01-01T00:00:00Z\n",
  "command": {
    "name": "usage",
    "data": {
      "groups": [
        {
          "name": "Gemini Models",
          "buckets": [
            { "id": "gemini-weekly", "name": "Weekly Limit Remaining", "window": "weekly", "remaining_fraction": 0.8, "reset_time": "2030-01-01T00:00:00Z" },
            { "id": "gemini-5h", "name": "Five Hour Limit Remaining", "window": "5h", "remaining_fraction": 0.95, "reset_time": "2030-01-01T05:00:00Z" }
          ]
        },
        {
          "name": "Claude and GPT models",
          "buckets": [
            { "id": "3p-weekly", "name": "Weekly Limit Remaining", "window": "weekly", "remaining_fraction": 1 },
            { "id": "3p-5h", "name": "Five Hour Limit Remaining", "window": "5h", "remaining_fraction": 1 }
          ]
        }
      ]
    }
  }
}
]]

t.group("antigravity (nix-config local patch)", function()
  t.test("parses `agy usage --json` command.data.groups into model windows", function()
    local host, p, ctx = env.provider("antigravity")
    local data = env.decode(host, USAGE_JSON)
    local snap, err = p.parse(data, ctx)
    t.eq(err, nil)
    t.ok(snap ~= nil)
    local w = ids(snap.windows)
    t.eq(#snap.windows, 4)
    t.near(w["gemini-weekly"].usedPercent, 20, 1e-6)
    t.eq(w["gemini-weekly"].kind, "weekly")
    t.eq(w["gemini-weekly"].label, "Gemini · Weekly")
    t.eq(w["gemini-weekly"].resetsAt, 1893456000)
    t.near(w["gemini-5h"].usedPercent, 5, 1e-6)
    t.eq(w["gemini-5h"].kind, "session")
    t.eq(w["gemini-5h"].label, "Gemini · Session")
    t.eq(w["3p-weekly"].label, "Claude & GPT · Weekly")
    t.eq(w["3p-5h"].label, "Claude & GPT · Session")
    t.eq(w["3p-5h"].resetsAt, nil)
  end)

  t.test("fetches quota from `agy usage --json` without HTTP and honors antigravity_models", function()
    local host, p, ctx = env.provider("antigravity")
    host.commands.agy = true
    host.runHandler = function(argv)
      if argv[1] == "env" and argv[2] == "AGY_CLI_DISABLE_AUTO_UPDATE=true" and argv[4] == "usage" then
        t.eq(argv[5], "--json")
        return { exitCode = 0, stdout = USAGE_JSON }
      end
      return nil
    end

    local snap, err = env.fetch(p, ctx)
    t.eq(err, nil)
    t.ok(snap ~= nil)
    t.eq(#snap.windows, 4)
    t.eq(#host.requests, 0, "agy usage answered without HTTP requests")

    host.config.antigravity_models = "gemini"
    local geminiSnap, err2 = env.fetch(p, ctx)
    t.eq(err2, nil)
    local gw = ids(geminiSnap.windows)
    t.eq(#geminiSnap.windows, 2)
    t.ok(gw["gemini-weekly"] ~= nil and gw["gemini-5h"] ~= nil)
    t.eq(gw["3p-weekly"], nil)
  end)

  t.test("falls back from a failing `agy usage` to username=antigravity-unified in the keyring", function()
    local host, p, ctx = env.provider("antigravity")
    host.commands.agy = true
    host.commands["secret-tool"] = true
    local keyringArgs = {}
    host.runHandler = function(argv)
      if argv[1] == "secret-tool" then
        table.insert(keyringArgs, argv[#argv])
        if argv[#argv] == "antigravity-unified" then
          return {
            exitCode = 0,
            stdout = '{"token":{"access_token":"unified-tok","token_type":"Bearer","expiry":"2030-01-01T00:00:00Z"},"unified":true,"auth_method":"consumer"}',
          }
        end
        return { exitCode = 1, stdout = "" }
      end
      if argv[1] == "env" and argv[4] == "usage" then
        return { exitCode = 1, stdout = "", stderr = "boom" }
      end
      return nil
    end
    env.serve(host, { retrieveUserQuotaSummary = env.fixture("antigravity_quota.json") })

    local snap, err = env.fetch(p, ctx)
    t.eq(err, nil)
    t.ok(snap ~= nil)
    t.eq(#keyringArgs, 1, "fresh unified token used without querying legacy username")
    t.eq(keyringArgs[1], "antigravity-unified")
    t.eq(env.headerOf(host.requests[1], "Authorization"), "Bearer unified-tok")
  end)

  t.test("still tries username=antigravity when unified is missing and agy is absent", function()
    local host, p, ctx = env.provider("antigravity")
    host.commands["secret-tool"] = true
    local keyringArgs = {}
    host.runHandler = function(argv)
      if argv[1] == "secret-tool" then
        table.insert(keyringArgs, argv[#argv])
        if argv[#argv] == "antigravity" then
          return { exitCode = 0, stdout = '{"access_token":"legacy-tok","expiry":"2030-01-01T00:00:00Z"}' }
        end
        return { exitCode = 1, stdout = "" }
      end
      return nil
    end
    env.serve(host, { retrieveUserQuotaSummary = env.fixture("antigravity_quota.json") })

    local snap, err = env.fetch(p, ctx)
    t.eq(err, nil)
    t.ok(snap ~= nil)
    t.eq(table.concat(keyringArgs, ","), "antigravity-unified,antigravity")
    t.eq(env.headerOf(host.requests[1], "Authorization"), "Bearer legacy-tok")
  end)

  t.test("a signed-out agy CLI reports expired (visible card) rather than not_configured", function()
    local host, p, ctx = env.provider("antigravity")
    host.commands.agy = true
    host.commands["secret-tool"] = true
    host.runHandler = function(argv)
      if argv[1] == "secret-tool" then
        return { exitCode = 1, stdout = "" }
      end
      if argv[1] == "env" and argv[4] == "usage" then
        return { exitCode = 1, stdout = "", stderr = "not signed in" }
      end
      return nil
    end

    t.ok(p.isConfigured(ctx), "installed agy CLI counts as configured")
    local snap, err = env.fetch(p, ctx)
    t.eq(snap, nil)
    t.ok(err ~= nil)
    t.eq(err.code, "expired")
    t.eq(#host.requests, 0)
  end)
end)

return nil
