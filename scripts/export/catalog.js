'use strict';

// Keep filtering independently testable without a browser or network access.
function matchesNote(text, query) {
  const normalize = value => value.normalize('NFC').toLocaleLowerCase('ru').replace(/\s+/g, ' ').trim();
  return normalize(text).includes(normalize(query));
}

if (typeof document !== 'undefined') {
  const search = document.getElementById('search');
  const articles = [...document.querySelectorAll('main article')];
  const links = [...document.querySelectorAll('nav li')];
  function filter() {
    let visible = 0;
    articles.forEach((article, index) => {
      const match = matchesNote(article.textContent, search.value);
      article.hidden = !match;
      links[index].hidden = !match;
      if (match) visible++;
    });
    document.getElementById('count').textContent = `Найдено: ${visible} из ${articles.length}`;
  }
  search.addEventListener('input', filter);
  filter();
}
if (typeof module !== 'undefined') module.exports = {matchesNote};
