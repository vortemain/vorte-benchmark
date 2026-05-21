const http = require("http");

const router = {
  GET: {},
  POST: {},
};

function register(method, path, handler) {
  router[method][path] = handler;
}

register("GET", "/ping", (req, res) => {
  res.writeHead(200, { "Content-Type": "application/json" });
  res.end(JSON.stringify({ status: "ok", timestamp: Date.now() }));
});

register("POST", "/serialize", (req, res) => {
  let body = "";
  req.on("data", (chunk) => { body += chunk; });
  req.on("end", () => {
    try {
      const data = JSON.parse(body);
      data.benchmark_processed = true;
      data.processed_at = Date.now();
      if (data.items) data.item_count = data.items.length;
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify(data));
    } catch (e) {
      res.writeHead(400, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ error: "invalid json" }));
    }
  });
});

register("GET", "/compute", (req, res) => {
  const data = [];
  for (let i = 0; i < 1000; i++) data.push(Math.random());
  data.sort((a, b) => a - b);
  let sum = 0;
  for (let i = 0; i < data.length; i++) sum += data[i];
  res.writeHead(200, { "Content-Type": "application/json" });
  res.end(JSON.stringify({
    sorted: data.slice(0, 10),
    sum: sum,
    min: data[0],
    max: data[data.length - 1],
    count: data.length,
  }));
});

register("GET", "/io-sim", (req, res) => {
  setTimeout(() => {
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ db_read: true, rows: 42, latency_ms: 5 }));
  }, 5);
});

const server = http.createServer((req, res) => {
  const handlers = router[req.method];
  if (handlers && handlers[req.url]) {
    handlers[req.url](req, res);
  } else {
    res.writeHead(404, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ error: "not found" }));
  }
});

server.listen(8001, "0.0.0.0", () => {
  console.log("Node.js benchmark server running on port 8001");
});
