import { loadPyodide } from "./runtime/pyodide.mjs";

// Emscripten imports its heap from JavaScript. Bound the Pyodide heap to 256 MiB.
const Memory = WebAssembly.Memory;
WebAssembly.Memory = class extends Memory {
  constructor(options) {
    super(options.shared ? options : {
      ...options,
      maximum: Math.min(options.maximum ?? 4096, 4096),
    });
  }
};

const outputLimit = 10000;
let output = "";
let errorOutput = "";
let session;
let readArtifacts;
let workspace;

function appendOutput(buffer, line) {
  return buffer.length >= outputLimit
    ? buffer
    : (buffer + line + "\n").slice(0, outputLimit);
}

async function openSession() {
  if (session) return session;
  session = await loadPyodide({
    indexURL: new URL("./runtime/", import.meta.url).href,
    jsglobals: Object.create(null),
    stdin: () => undefined,
    stdout: (line) => { output = appendOutput(output, line); },
    stderr: (line) => { errorOutput = appendOutput(errorOutput, line); },
  });
  await session.loadPackage(["numpy", "pandas"]);
  const bootstrap = await fetch("./artifacts.py");
  if (!bootstrap.ok) throw new Error("Python helpers could not be loaded.");
  session.runPython(await bootstrap.text());
  readArtifacts = session.globals.get("_finish_agent_run");
  workspace = session.runPython("{'__name__': '__main__', 'show_table': show_table, 'show_chart': show_chart}");
  return session;
}

globalThis.onmessage = async ({ data: code }) => {
  output = "";
  errorOutput = "";
  let error;
  try {
    const result = await session.runPythonAsync(code, { globals: workspace });
    result?.destroy?.();
  } catch (exception) {
    error = String(exception).slice(0, 4000);
  }
  const artifacts = JSON.parse(readArtifacts());
  globalThis.postMessage({ output, errorOutput, error, artifacts });
};

openSession().then(
  () => globalThis.postMessage({ ready: true }),
  (error) => globalThis.postMessage({ fatal: true, error: String(error).slice(0, 4000) }),
);
