// dsh-hide-context-rows — browser half.
//
// DSH 0.2.2-rc.3 起，对话流会把每次请求注入的 runtime context（time-context、
// ptc-mode 等）渲染成「上下文注入 · <producer>」的 DisclosureRow。这些行是
// 持久化的 context 消息在 chat 里的投影，核心没有提供开关。
//
// 这里只做一件事：在聊天 DOM 里把这类行隐藏掉。判据是行内承载 producer 的
// span[data-context-source]（与语言无关），向上找到 DisclosureRow 的根节点。
// 轨迹页、会话事件、模型输入都不受影响 —— 只是不画这几行。
//
// 卸载插件即恢复；也可以在控制台调用 window.__dshHideContextRows.off() 临时关。
(function (root) {
  if (!root || !root.__ModuleLoader__ || typeof root.__ModuleLoader__.load !== 'function') return;

  root.__ModuleLoader__.load({
    id: 'dsh-hide-context-rows',
    factory: function () {
      var module = { exports: {} };
      var exports = module.exports;

      var MARK = 'data-dsh-hcr-hidden';
      var STYLE_ID = 'dsh-hide-context-rows-style';
      // CSS 负责首屏与稳定态，MutationObserver/JS 负责兜住 :has 与虚拟列表重绘。
      var CSS = 'div:has(> [data-disclosure-header] [data-context-source]){display:none!important}';

      var observer = null;
      var frame = 0;
      var enabled = true;
      var hiddenCount = 0;

      function hideRow(span) {
        var header = span.closest ? span.closest('[data-disclosure-header]') : null;
        var row = header && header.parentElement;
        if (!row || row.getAttribute(MARK) === '1') return;
        row.setAttribute(MARK, '1');
        row.style.display = 'none';
        hiddenCount += 1;
        if (root.document && root.document.documentElement) {
          root.document.documentElement.setAttribute('data-dsh-hcr', 'on');
          root.document.documentElement.setAttribute('data-dsh-hcr-count', String(hiddenCount));
        }
      }

      function sweep() {
        if (!enabled) return;
        var spans = document.querySelectorAll('[data-context-source]');
        for (var i = 0; i < spans.length; i++) hideRow(spans[i]);
      }

      function schedule() {
        if (!enabled || frame) return;
        frame = root.requestAnimationFrame(function () {
          frame = 0;
          sweep();
        });
      }

      function start() {
        enabled = true;
        if (!document.getElementById(STYLE_ID)) {
          var style = document.createElement('style');
          style.id = STYLE_ID;
          style.textContent = CSS;
          (document.head || document.documentElement).appendChild(style);
        }
        sweep();
        if (!observer && typeof MutationObserver === 'function' && document.body) {
          observer = new MutationObserver(schedule);
          observer.observe(document.body, { childList: true, subtree: true });
        }
        try { console.info('[dsh-hide-context-rows] active, hidden=' + hiddenCount); } catch (e) { /* ignore */ }
      }

      function stop() {
        enabled = false;
        if (observer) { observer.disconnect(); observer = null; }
        var style = document.getElementById(STYLE_ID);
        if (style && style.parentNode) style.parentNode.removeChild(style);
        var hidden = document.querySelectorAll('[' + MARK + ']');
        for (var i = 0; i < hidden.length; i++) {
          hidden[i].style.display = '';
          hidden[i].removeAttribute(MARK);
        }
        hiddenCount = 0;
        try {
          document.documentElement.removeAttribute('data-dsh-hcr');
          document.documentElement.removeAttribute('data-dsh-hcr-count');
        } catch (e) { /* ignore */ }
      }

      function apply(ctx) {
        try {
          start();
          if (ctx && typeof ctx.effect === 'function') {
            ctx.effect(function () {
              return function () { stop(); };
            }, 'dsh-hide-context-rows');
          }
        } catch (error) {
          try { console.error('[dsh-hide-context-rows] init failed', error); } catch (e) { /* ignore */ }
        }
      }

      root.__dshHideContextRows = {
        on: start,
        off: stop,
        get active() { return enabled; },
        get hidden() { return hiddenCount; }
      };

      exports.inject = [];
      exports.apply = apply;
      return module.exports;
    }
  });
})(typeof window !== 'undefined' ? window : null);
