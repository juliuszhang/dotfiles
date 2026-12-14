-- 普通格式化由 Conform 校验 changedtick。IntelliJ 需要保留独立的 5 秒超时，
-- 同时避免把旧响应应用到已经编辑、卸载或重新连接的文件。
local api, async = vim.api, vim.async
local pending = {}

local function cancel(buf, client_id)
  local job = pending[buf]
  if job and (not client_id or job.client.id == client_id) then
    pending[buf] = nil
    job.task:close()
  end
end

api.nvim_create_autocmd({ "BufUnload", "LspDetach", "BufFilePre" }, {
  group = api.nvim_create_augroup("UserAsyncFormat", { clear = true }),
  callback = function(event)
    cancel(event.buf, event.event == "LspDetach" and event.data.client_id or nil)
  end,
})

local function intellij(buf, client)
  local tick = api.nvim_buf_get_changedtick(buf)
  local params = vim.lsp.util.make_formatting_params()
  local timeout = require("intellij-lsp.editor").FORMAT_TIMEOUT_MS or 5000
  local job = { client = client }
  pending[buf] = job
  job.task = async.run(function()
    local request = async.run(function()
      return async.await(function(done)
        local ok, id = client:request("textDocument/formatting", params, function(err, edits)
          job.finished = true
          done(err, edits)
        end, buf)
        if not ok then
          error("IntelliJ 连接已关闭", 0)
        end
        job.id = id
      end)
    end)
    return async.timeout(timeout, request)
  end)

  -- 超时计时器的清理可能在 fast event 中完成。切回主循环后再访问编辑器。
  job.task:on_complete(vim.schedule_wrap(function(failure, err, edits)
    if job.id and not job.finished and client.requests[job.id] then
      client:cancel_request(job.id)
    end
    if pending[buf] ~= job then
      return
    end
    pending[buf] = nil
    if failure or err then
      local reason = failure or err.message or tostring(err)
      vim.notify(
        "IntelliJ 格式化失败，" .. (reason == "timeout" and "请求超时" or tostring(reason)),
        vim.log.levels.WARN
      )
      return
    end
    if
      edits
      and #edits > 0
      and api.nvim_buf_is_loaded(buf)
      and vim.lsp.buf_is_attached(buf, client.id)
      and api.nvim_buf_get_changedtick(buf) == tick
      and vim.bo[buf].modifiable
    then
      vim.lsp.util.apply_text_edits(edits, buf, client.offset_encoding)
    end
  end))
end

return function()
  local buf = api.nvim_get_current_buf()
  cancel(buf)
  local client = vim.lsp.get_clients({ bufnr = buf, name = "intellij", method = "textDocument/formatting" })[1]
  if client then
    intellij(buf, client)
  else
    require("conform").format({ bufnr = buf, async = true })
  end
end
