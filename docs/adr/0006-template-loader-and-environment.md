# ADR-0006: Template loader and environment

## Status
Accepted (2026-10-25)

## Context
Every piece built so far (`GingerParseTemplate`, `GingerRenderTemplate`)
takes a template as a raw Pascal string the caller already has in hand.
There is no concept of "render the template named X", which is what
`{% include %}` and `{% extends %}` (ADR-0007) both need: given a name,
produce that template's parsed body. This ADR adds that lookup mechanism
on its own, with no new template syntax, so ADR-0007 can be scoped to the
tags themselves rather than also inventing loading from scratch.

## Decisions

1. **A loader is a method pointer, not an interface hierarchy.**
   `TGingerLoaderFunc = function(const Name: string; out Source: string):
   Boolean of object`. `of object` (not a plain function pointer) so a
   loader can carry state (a base directory, an in-memory map) as fields
   on whatever object owns the method, the same shape already used for
   `TGingerContext`-less state elsewhere in this codebase (e.g.
   `TGingerFilterFunc` in ADR-0004). Returns `False` for "no such
   template" rather than raising, so `TGingerEnvironment` (below) decides
   the exception, not the loader.

2. **Two ready-made loaders ship in `GingerLoader.pas`:**
   - `TGingerDictLoader`: an in-memory `name -> source` map
     (`SetTemplate(Name, Source)`), for embedded templates and for tests
     that don't want real files on disk.
   - `TGingerFileSystemLoader`: `Name` is a relative path resolved under
     one `BaseDir`. Rejects a `Name` that escapes `BaseDir` after
     resolution (`..` traversal) - a template name is caller-controlled
     input, not necessarily trusted, and this is cheap to get right now
     rather than retrofit later.
   Both expose their lookup as a method matching `TGingerLoaderFunc`, so
   `Environment.Loader := MyDictLoader.Load` (or `MyFsLoader.Load`) is the
   entire wiring step.

3. **`TGingerEnvironment` owns a loader and a parse cache.**
   `GetTemplate(const Name: string): TGingerTplNodeArray` checks a
   `name -> TGingerTplNodeArray` cache first; on a miss it calls `Loader`,
   parses the result with `GingerParseTemplate`, caches it, and returns
   it. A `Loader` returning `False`, or `Loader` being unassigned, raises
   `EGingerTemplateNotFound`. The environment owns every cached AST and
   frees them all (`FreeTplNodes` per entry) in its own destructor -
   nothing downstream (a future `include`/`extends` evaluator) ever frees
   a template it didn't parse itself.

4. **No cache invalidation.** Once loaded, a template's parsed AST is
   reused for the environment's whole lifetime; editing the underlying
   file/dict entry has no effect until a fresh `TGingerEnvironment` is
   created. Mtime-based or explicit-invalidation reloading is a
   deliberate gap - matches ADR-0004's "no 80th-level magic" instruction:
   a long-running process that wants to pick up template edits restarts
   its environment, which is one line, rather than this ADR growing a
   file-watcher.

5. **A convenience render entry point**, usable standalone even before
   ADR-0007 exists: `TGingerEnvironment.RenderTemplate(const Name: string;
   Ctx: TGingerContext): string` = `GetTemplate` then
   `GingerRenderTemplate`. This makes "render this named template against
   this context" a complete, useful feature on its own - an app with no
   need for inheritance can already stop here.

6. **Test strategy.** No upstream Jinja test module maps directly to a
   loader (`FileSystemLoader`/`DictLoader` in Jinja's own `loaders.py`
   are thin enough that its tests are mostly integration tests via
   `environment.get_template`); tests here are hand-written against
   `TGingerDictLoader` (no real filesystem dependency in the test
   project) covering: cache hit avoids re-parsing (observable via a
   loader that counts calls), unknown name raises
   `EGingerTemplateNotFound`, and `TGingerFileSystemLoader`'s `..`
   rejection.

## Consequences
`{% include %}` and `{% extends %}` (ADR-0007) can be specified purely in
terms of "ask the environment for a template by name"; this ADR is a
prerequisite, not a speculative abstraction, since both of those tags are
why a loader exists at all.
