// Runs in the hosted document. Start the requests in the head while the
// browser parses the page. Only execute the selected copy of each script.
function prepareCloudPage(base, styles, scripts) {
  globalThis.__OPENSEEK_ASSET_BASE__ = base;
  const cdn = "https://seekmoon-assets.moonbitlang.cn";
  const useCDN =
    location.origin === "https://moonbit365.com" ||
    location.origin === "https://moonbit365.cn";
  const relList = document.createElement("link").relList;

  function select(file, kind) {
    const path = base + file;
    const rel = kind === "module" ? "modulepreload" : "preload";
    if (!relList.supports(rel)) return Promise.resolve(path);

    function preload(url) {
      return new Promise((resolve, reject) => {
        const link = document.createElement("link");
        link.rel = rel;
        if (kind !== "module") link.as = kind;
        link.crossOrigin = "anonymous";
        link.onload = () => resolve(url);
        link.onerror = reject;
        link.href = url;
        document.head.append(link);
      });
    }

    if (!useCDN) return preload(path).catch(() => path);
    const remote = preload(cdn + path);
    let timer;
    const local = new Promise(resolve => {
      timer = setTimeout(resolve, 4000);
      remote.catch(resolve);
    }).then(() => preload(path));
    return Promise.any([remote, local]).catch(() => path).finally(() => clearTimeout(timer));
  }

  const frontend = select("/assets/frontend.js", "module");
  const sheets = styles.map(file => {
    const url = select(file, "style");
    const sheet = document.createElement("link");
    sheet.rel = "stylesheet";
    sheet.crossOrigin = "anonymous";
    document.head.append(sheet); // Reserve its position in the CSS cascade.
    return url.then(href => new Promise(resolve => {
      sheet.onload = sheet.onerror = resolve;
      sheet.href = href;
    }));
  });
  const sources = scripts.map(({ file, type }) => ({ type, url: select(file, type) }));

  return async () => {
    await Promise.all(sheets);
    // Classic scripts run in document order before deferred module scripts.
    for (const kind of ["script", "module"]) {
      for (const { type, url } of sources) {
        if (type !== kind) continue;
        const src = await url;
        await new Promise(resolve => {
          const script = document.createElement("script");
          if (type === "module") script.type = "module";
          script.crossOrigin = "anonymous";
          script.onload = script.onerror = resolve;
          script.src = src;
          document.body.append(script);
        });
      }
    }
    await import(await frontend);
  };
}

export function cloudPage(index, release) {
  const entry = '<script type="module" src="/assets/frontend.js"></script>';
  const charset = '<meta charset="UTF-8" />';
  if (!index.includes(charset) || !index.includes(entry)) {
    throw new Error("Browser index is missing the charset or frontend module entry");
  }
  const styles = [];
  const scripts = [];
  const html = index.replace(entry, '<script type="module">await startCloudPage();</script>')
    .replace(/<link rel="stylesheet" href="(\/assets\/[^"]+)"\s*\/?>/g, (_, file) => {
      styles.push(file);
      return "";
    })
    .replace(/<script (type="module" )?src="(\/assets\/[^"]+)"><\/script>/g, (_, module, file) => {
      scripts.push({ file, type: module ? "module" : "script" });
      return "";
    });
  const args = [`/console/releases/${encodeURIComponent(release)}`, styles, scripts];
  const head = `<script>const startCloudPage = (${prepareCloudPage})(${args.map(x => JSON.stringify(x)).join(", ")});</script>`;
  const cspMeta = /<meta\b[^>]*http-equiv=["']Content-Security-Policy["'][^>]*>/i;
  if (cspMeta.test(html)) {
    return html.replace(cspMeta, (tag) => tag + "\n" + head);
  }
  return html.replace(charset, () => charset + "\n" + head);
}
