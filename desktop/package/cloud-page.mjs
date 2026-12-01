// The hosted /cloud document alone uses the CDN. All hosts keep index.html.
export function cloudPage(index, release) {
  const entry = '<script type="module" src="/assets/frontend.js"></script>';
  const charset = '<meta charset="UTF-8" />';
  if (!index.includes(charset) || !index.includes(entry)) {
    throw new Error("Browser index is missing the charset or frontend module entry");
  }
  const head = `<script>
const cloudFrontend = (() => {
  const path = "/console/releases/${encodeURIComponent(release)}/assets/frontend.js";
  if (location.origin !== "https://moonbit365.com" ||
      !document.createElement("link").relList.supports("modulepreload")) return path;

  function preload(url) {
    return new Promise((resolve, reject) => {
      const link = document.createElement("link");
      link.rel = "modulepreload";
      link.crossOrigin = "anonymous";
      link.onload = () => resolve(url);
      link.onerror = reject;
      link.href = url;
      document.head.append(link);
    });
  }

  let timer;
  const cdn = preload("https://seekmoon-assets.moonbitlang.cn" + path);
  const origin = new Promise(resolve => {
    timer = setTimeout(resolve, 4000);
    cdn.catch(resolve);
  }).then(() => preload(path));
  return Promise.any([cdn, origin]).finally(() => clearTimeout(timer));
})();
</script>`;
  return index.replace(charset, charset + "\n" + head)
    .replace(entry, '<script type="module">await import(await cloudFrontend);</script>');
}
