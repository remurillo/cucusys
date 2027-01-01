{{flutter_js}}
{{flutter_build_config}}

(function () {
  const showBootError = (msg) => {
    const el = document.getElementById('boot-loader');
    if (!el) return;
    el.textContent = '';
    const title = document.createElement('div');
    title.style.color = '#f87171';
    title.style.fontWeight = '600';
    title.textContent = 'No se pudo iniciar CucuSys Web';
    const detail = document.createElement('div');
    detail.style.maxWidth = '520px';
    detail.style.textAlign = 'center';
    detail.style.color = '#94a3b8';
    detail.style.fontSize = '13px';
    detail.textContent = String(msg || 'Error desconocido');
    el.appendChild(title);
    el.appendChild(detail);
  };

  try {
    _flutter.loader.load({
      config: {
        canvasKitBaseUrl: 'canvaskit/',
      },
      onEntrypointLoaded: async function (engineInitializer) {
        try {
          const appRunner = await engineInitializer.initializeEngine({
            canvasKitBaseUrl: 'canvaskit/',
          });
          await appRunner.runApp();
          const loader = document.getElementById('boot-loader');
          if (loader) loader.remove();
        } catch (err) {
          console.error('CucuSys Web init error:', err);
          showBootError(err && err.message ? err.message : err);
        }
      },
    });
  } catch (err) {
    console.error('CucuSys Web bootstrap error:', err);
    showBootError(err && err.message ? err.message : err);
  }
})();
