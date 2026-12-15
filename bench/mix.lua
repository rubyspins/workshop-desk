-- wrk script: a signed-in member reading. Of every 20 requests 10 are the workshop list,
-- 5 a workshop page, 3 the JSON endpoint and 2 My Bookings. Env: BENCH_COOKIE.
local headers = {["Cookie"] = os.getenv("BENCH_COOKIE")}
local paths = {}
local function add(path, times) for _ = 1, times do paths[#paths + 1] = path end end
add("/workshops", 10); add("/workshops/2", 5); add("/api/workshops/2", 3); add("/bookings", 2)
local n = 0

function request()
  n = (n + 7) % #paths -- 7 and 20 share no factor, so this visits every entry in turn
  return wrk.format("GET", paths[n + 1], headers)
end
