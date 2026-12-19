// Picks the page language: the visitor's earlier choice, else the browser's.
(function () {
  var root = document.documentElement;
  var saved = null;
  try { saved = localStorage.getItem('ccgram-lang'); } catch (e) {}
  function browserLang() {
    var list = navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language || ''];
    for (var i = 0; i < list.length; i++) {
      var l = (list[i] || '').toLowerCase();
      if (l.indexOf('zh') === 0) return 'zh';
      if (l.indexOf('en') === 0) return 'en';
    }
    return 'en';
  }
  var lang = saved === 'zh' || saved === 'en' ? saved : browserLang();

  function apply(l) {
    root.setAttribute('data-lang', l);
    root.setAttribute('lang', l === 'zh' ? 'zh-CN' : 'en');
    var t = root.getAttribute('data-title-' + l);
    if (t) document.title = t;
    if (document.body) applyBody(l);
  }
  // Pieces that live in attributes, not in the two language spans.
  function applyBody(l) {
    var imgs = document.querySelectorAll('img[data-alt-' + l + ']');
    for (var i = 0; i < imgs.length; i++) imgs[i].alt = imgs[i].getAttribute('data-alt-' + l);
    var buttons = document.querySelectorAll('.lang-switch');
    for (var j = 0; j < buttons.length; j++) {
      buttons[j].setAttribute('aria-label', l === 'zh' ? 'Switch to English' : '切换到中文');
    }
  }

  apply(lang);
  document.addEventListener('DOMContentLoaded', function () {
    applyBody(lang);
    var buttons = document.querySelectorAll('.lang-switch');
    for (var i = 0; i < buttons.length; i++) {
      buttons[i].addEventListener('click', function () {
        lang = lang === 'zh' ? 'en' : 'zh';
        try { localStorage.setItem('ccgram-lang', lang); } catch (e) {}
        apply(lang);
      });
    }
  });
})();
