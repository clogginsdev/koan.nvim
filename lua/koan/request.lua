local M = {}

function M.cancel(owner)
  local previous = owner._request
  owner._request = nil
  if previous then
    for _, job in ipairs(previous.jobs) do
      job.stop()
    end
    previous.jobs = {}
  end
end

function M.begin(owner, valid)
  M.cancel(owner)
  local request = { jobs = {} }
  owner._request = request

  function request.active()
    return owner._request == request and (not valid or valid())
  end

  function request.track(job)
    if job and job.stop and request.active() then
      request.jobs[#request.jobs + 1] = job
    end
  end

  function request.finish()
    request.jobs = {}
    if owner._request == request then
      owner._request = nil
    end
  end

  function request.defer(fn, delay)
    local timer = vim.defer_fn(function()
      if request.active() then
        fn()
      end
    end, delay)
    request.track({ stop = function()
      if not timer:is_closing() then
        timer:close()
      end
    end })
  end

  return request
end

return M
