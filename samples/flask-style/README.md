# flask-style

A minimal Flask-shaped template layout, rendered with Ginger instead
of Jinja2/Flask itself: a `templates/` directory with a base layout,
a shared partial, and two pages that extend it.

```
templates/
  layout.html   base: <head>, nav include, content/footer blocks
  _nav.html     shared nav, pulled in via {% include %}
  index.html    extends layout.html, overrides "content" (loop over posts)
  about.html    extends layout.html, overrides "content" and "footer"
                (footer calls {{ super() }} to keep the base copyright line)
flasksite.lpr   builds the context in Pascal and renders both pages
```

## Run it

```
lazbuild flasksite.lpi
./flasksite.exe
```

Prints both rendered pages to stdout. `flasksite.lpr` is the part
worth reading first — it's the whole integration surface: a
`TGingerFileSystemLoader` pointed at `templates/`, a
`TGingerEnvironment`, and a `TGingerContext` holding the `posts` list
and `about_text` string each page uses.
