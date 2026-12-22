// Adds "Wasla phone" to the cameras and microphones of this page. Frames come from bridge.html, an
// extension frame that talks to the Wasla app; nothing connects until the page picks the Wasla device.
(() => {
  const BRIDGE = window.WASLA_BRIDGE || "chrome-extension://blajiiglanhfoinagbciaglmejoochia/bridge.html";
  const VIDEO = "wasla-phone-camera";
  const AUDIO = "wasla-phone-microphone";
  const media = navigator.mediaDevices;
  if (!media || !window.MediaStreamTrackGenerator || !window.VideoDecoder) return;
  const real = { list: media.enumerateDevices.bind(media), get: media.getUserMedia.bind(media) };
  const videos = new Set();
  const audios = new Set();
  let frame = null;
  let decoder = null;
  let codec = "";
  let waitingForKey = true;
  let audioTime = 0;

  media.enumerateDevices = async () => {
    const devices = await real.list();
    // Plain objects with their own values: MediaDeviceInfo cannot be constructed.
    const ours = [["videoinput", VIDEO], ["audioinput", AUDIO]].map(([kind, id]) => {
      const label = kind === "videoinput" ? "Wasla phone" : "Wasla phone microphone";
      const value = {};
      for (const [name, text] of Object.entries({ kind, deviceId: id, label, groupId: "wasla" })) Object.defineProperty(value, name, { value: text, enumerable: true });
      Object.defineProperty(value, "toJSON", { value: () => ({ kind, deviceId: id, label, groupId: "wasla" }) });
      return value;
    });
    return devices.concat(ours);
  };

  const wants = (constraint, id) => {
    const wanted = constraint && constraint.deviceId;
    return !!wanted && [].concat(wanted.exact || wanted.ideal || wanted).includes(id);
  };
  media.getUserMedia = async (constraints = {}) => {
    const video = wants(constraints.video, VIDEO);
    const audio = wants(constraints.audio, AUDIO);
    if (!video && !audio) return real.get(constraints);
    const rest = { video: video ? false : constraints.video || false, audio: audio ? false : constraints.audio || false };
    const stream = rest.video || rest.audio ? await real.get(rest) : new MediaStream();
    if (video) stream.addTrack(track("video", videos, VIDEO, "Wasla phone"));
    if (audio) stream.addTrack(track("audio", audios, AUDIO, "Wasla phone microphone"));
    connect();
    return stream;
  };

  function track(kind, set, deviceId, label) {
    const generator = new MediaStreamTrackGenerator({ kind });
    const sink = { writer: generator.writable.getWriter(), track: generator };
    set.add(sink);
    return dress(generator, sink, set, deviceId, label);
  }
  function dress(target, sink, set, deviceId, label) {
    const settings = target.getSettings.bind(target);
    Object.defineProperty(target, "label", { value: label, configurable: true });
    target.getSettings = () => ({ ...settings(), deviceId, groupId: "wasla" });
    const stop = target.stop.bind(target);
    target.stop = () => { stop(); set.delete(sink); release(); };
    const clone = target.clone.bind(target);
    target.clone = () => dress(clone(), sink, set, deviceId, label);
    return target;
  }
  function release() {
    if (videos.size || audios.size || !frame) return;
    frame.remove();
    frame = null;
    if (decoder && decoder.state !== "closed") decoder.close();
    decoder = null;
    codec = "";
  }
  function connect() {
    if (frame) return;
    frame = document.createElement("iframe");
    frame.src = BRIDGE;
    frame.style.display = "none";
    (document.body || document.documentElement).appendChild(frame);
  }

  function write(set, data) {
    for (const sink of set) {
      if (sink.track.readyState === "ended") { set.delete(sink); continue; }
      // A sink that has not taken the last one yet skips this one rather than queueing.
      if (sink.writer.desiredSize > 0) sink.writer.write(data.clone()).catch(() => set.delete(sink));
    }
    data.close();
  }
  function configure() {
    if (decoder && decoder.state !== "closed") decoder.close();
    decoder = new VideoDecoder({ output: picture => write(videos, picture), error: () => { codec = ""; decoder = null; } });
    decoder.configure({ codec, optimizeForLatency: true });
    waitingForKey = true;
  }
  addEventListener("message", event => {
    if (!frame || event.source !== frame.contentWindow || !(event.data instanceof ArrayBuffer)) return;
    const bytes = new Uint8Array(event.data);
    if (bytes[0] === 1) {
      codec = new TextDecoder().decode(bytes.subarray(1));
      if (codec) configure();
    } else if (bytes[0] === 2 && codec && videos.size) {
      if (!decoder) configure();
      const key = bytes[1] === 1;
      if (waitingForKey && !key) return;
      waitingForKey = false;
      const timestamp = Number(new DataView(event.data, 2, 8).getBigInt64(0));
      decoder.decode(new EncodedVideoChunk({ type: key ? "key" : "delta", timestamp, data: bytes.subarray(10) }));
    } else if (bytes[0] === 3 && audios.size) {
      const data = bytes.slice(1);
      const count = data.byteLength >> 2;
      if (!count) return;
      write(audios, new AudioData({ format: "s16", sampleRate: 48000, numberOfChannels: 2, numberOfFrames: count, timestamp: audioTime, data }));
      audioTime += Math.round(count * 1e6 / 48000);
    }
  });
})();
