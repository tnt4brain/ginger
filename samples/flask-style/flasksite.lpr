program FlaskSite;

{ A Flask-style template layout rendered with Ginger: templates/
  holds a base layout (layout.html), a shared partial (_nav.html),
  and two pages that extend the layout (index.html, about.html) --
  the same shape as a typical Flask/Jinja2 project, just driven from
  Pascal instead of Python. Run it from this directory so the
  relative "templates" path below resolves; it prints both rendered
  pages to stdout. }

{$mode objfpc}{$H+}

uses
  SysUtils, GingerLoader, GingerContext, GingerValue;

var
  Loader: TGingerFileSystemLoader;
  Env: TGingerEnvironment;
  Ctx: TGingerContext;
  Posts: TGingerValueArray;

function Post(const Slug, Title, Author: string): TGingerValue;
begin
  Result := GingerDictSet(GingerDictSet(GingerDictSet(
    GingerEmptyDict, 'slug', GingerStr(Slug)),
    'title', GingerStr(Title)),
    'author', GingerStr(Author));
end;

begin
  Loader := TGingerFileSystemLoader.Create(ExtractFilePath(ParamStr(0)) + 'templates');
  Env := TGingerEnvironment.Create;
  Env.Loader := @Loader.Load;
  Env.DefaultAutoescape := True;

  SetLength(Posts, 2);
  Posts[0] := Post('hello-ginger', 'Hello, Ginger', 'Sergei');
  Posts[1] := Post('template-inheritance', 'Template inheritance, explained', 'Sergei');

  Ctx := TGingerContext.Create;
  try
    Ctx.SetVar('posts', GingerList(Posts));
    WriteLn('=== index.html ===');
    WriteLn(Env.RenderTemplate('index.html', Ctx));

    Ctx.SetVar('about_text', GingerStr('A small sample site showing extends/block/super() and include.'));
    WriteLn('=== about.html ===');
    WriteLn(Env.RenderTemplate('about.html', Ctx));
  finally
    Ctx.Free;
    Env.Free;
    Loader.Free;
  end;
end.
