// Runs in the extension's own frame: takes the stream from the Wasla app and passes it to the page.
(() => {
  const config = self.WASLA_CONFIG;
  const allowed = origin => /^https:\/\/(meet\.google\.com|([a-z0-9-]+\.)*zoom\.us)$/.test(origin)
    || (config && config.testOrigin === origin);
  const parentOrigin = location.ancestorOrigins[0];
  if (!config || !parentOrigin || !allowed(parentOrigin)) return;
  function connect() {
    const socket = new WebSocket("ws://127.0.0.1:" + config.port);
    socket.binaryType = "arraybuffer";
    socket.onopen = () => socket.send(config.token);
    socket.onmessage = event => parent.postMessage(event.data, parentOrigin, [event.data]);
    socket.onclose = () => setTimeout(connect, 2000);
  }
  connect();
})();
