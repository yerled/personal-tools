(function (w) {
  function createInlineAiState() {
    return {
      visible: false,
      title: "",
      subtitle: "",
      statusText: "",
      result: "",
      error: "",
      loading: false,
      canApply: false,
      applyLabel: "应用",
      sourceSnapshot: ""
    };
  }
  function resetInlineAiState(state) {
    if (!state) return;
    state.visible = false;
    state.loading = false;
    state.result = "";
    state.error = "";
    state.statusText = "";
  }
  function setInlineAiGuide(state, opts) {
    if (!state) return;
    opts = opts || {};
    state.visible = true;
    state.title = opts.title || "AI";
    state.subtitle = opts.subtitle || "";
    state.statusText = opts.statusText || "本地静态版未接入 AI";
    state.result = opts.result || "当前为 FeHelper JSON 格式化的离线移植版，AI 相关能力已禁用。";
    state.error = "";
    state.loading = false;
    state.canApply = false;
  }
  function runInlineToolAi() {}
  function copyInlineAiResult() {}
  function extractJsonCandidate() { return null; }
  function getInlineAiTaskFromUrl() { return null; }
  function renderInlineMarkdown(text) {
    return String(text || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/\n/g, "<br>");
  }

  w.createInlineAiState = createInlineAiState;
  w.resetInlineAiState = resetInlineAiState;
  w.setInlineAiGuide = setInlineAiGuide;
  w.runInlineToolAi = runInlineToolAi;
  w.copyInlineAiResult = copyInlineAiResult;
  w.extractJsonCandidate = extractJsonCandidate;
  w.getInlineAiTaskFromUrl = getInlineAiTaskFromUrl;
  w.renderInlineMarkdown = renderInlineMarkdown;
  w.AI = {
    getBuiltInAvailability: function () {
      return Promise.resolve({ supported: false, availability: "unsupported", message: "离线移植版未启用本地 AI" });
    }
  };
})(window);
