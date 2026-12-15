const worker = new Worker("python-worker.mjs", { type: "module" });
let pending;

function finish(result) {
  if (result.ready) {
    globalThis.OllamaPython.ready();
    return;
  }
  if (pending === undefined) {
    globalThis.OllamaPython.fail(result.error ?? "Не удалось запустить Python.");
    return;
  }
  const id = pending;
  pending = undefined;
  globalThis.OllamaPython.finish(id, JSON.stringify(result));
}

worker.onmessage = ({ data }) => finish(data);
worker.onerror = () => finish({ fatal: true, error: "Не удалось запустить Python в Android WebView." });
globalThis.runAgentPython = (id, code) => {
  pending = id;
  worker.postMessage(code);
};
