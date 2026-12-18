// fhir-site's page shell: what a page does beyond the template's own scripts.
(function () {
  var here = document.currentScript;
  var scripts = here ? here.src.replace(/fhir-site\/[^\/]*$/, 'js/') : 'assets/js/';

  // load : (listof name) (-> void) -> void   the template's scripts of these names, one after another
  function load(names, done) {
    if (!names.length) { done(); return; }
    var s = document.createElement('script');
    s.src = scripts + names[0];
    s.onload = function () { load(names.slice(1), done); };
    document.head.appendChild(s);
  }

  // The syntax highlighter is 470 KB and most pages show no code: it is fetched where a page has
  // something to highlight, and told to wait until its languages are there.
  function highlight() {
    if (!document.querySelector('[class*="language-"]')) return;
    window.Prism = window.Prism || {};
    window.Prism.manual = true;
    load(['prism.js', 'prism-fhirpath.js', 'prism-cql.js'], function () { window.Prism.highlightAll(); });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', highlight);
  else highlight();
})();
