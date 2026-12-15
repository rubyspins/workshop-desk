-- wrk script: one signed-in member books a seat, then cancels that booking, over and over
-- (POST /api/workshops/:id/bookings -> 201 {"id": n}, then DELETE /api/bookings/n -> 204).
-- Run with one thread and one connection, so the requests strictly alternate.
-- Env: BENCH_COOKIE (the Cookie header), BENCH_CSRF (X-CSRF-Token), BENCH_WORKSHOP (id).
-- A run can stop between the two requests; bench/run cancels whatever is left open (from
-- My Bookings) before the next run.
local cookie = os.getenv("BENCH_COOKIE")
local token = os.getenv("BENCH_CSRF")
local workshop = os.getenv("BENCH_WORKSHOP")
booking = nil
ok_book, ok_cancel, other = 0, 0, 0
local threads = {}

function setup(thread)
  table.insert(threads, thread)
end

function request()
  local headers = {["Cookie"] = cookie, ["X-CSRF-Token"] = token, ["Accept"] = "application/json"}
  if booking then
    return wrk.format("DELETE", "/api/bookings/" .. booking, headers)
  end
  headers["Content-Type"] = "application/json"
  return wrk.format("POST", "/api/workshops/" .. workshop .. "/bookings", headers, "")
end

function response(status, headers, body)
  if status == 201 then
    ok_book = ok_book + 1
    booking = string.match(body, '"id"%s*:%s*(%d+)')
  elseif status == 204 then
    ok_cancel = ok_cancel + 1
    booking = nil
  else
    other = other + 1
    booking = nil
  end
end

function done(summary, latency, requests)
  local b, c, o = 0, 0, 0
  for _, t in ipairs(threads) do
    b = b + t:get("ok_book"); c = c + t:get("ok_cancel"); o = o + t:get("other")
  end
  io.write(string.format("PAIR booked=%d cancelled=%d other=%d\n", b, c, o))
end
