{$mode objfpc}{$H+}
program fpmake;

{ Builds and installs Ginger via fppkg, Free Pascal's own package
  manager -- a separate distribution channel from Lazarus's OPM, which
  src/GingerLib.lpk already serves. Keep this unit list and order in
  sync with GingerLib.lpk's <Files> list. }

uses
  fpmkunit;

var
  P: TPackage;

begin
  with Installer do
  begin
    P := AddPackage('ginger');
    P.Version := '0.11.0';
    P.Author := 'Sergei Pechenko';
    P.License := 'BSD-3-Clause';
    P.HomepageURL := 'https://github.com/tnt4brain/ginger';
    P.Description := 'Jinja2-syntax template engine for Free Pascal/Lazarus';

    P.SourcePath.Add('src');

    P.Targets.AddUnit('GingerLexer.pas');
    P.Targets.AddUnit('GingerExprLexer.pas');
    P.Targets.AddUnit('GingerAst.pas');
    P.Targets.AddUnit('GingerParser.pas');
    P.Targets.AddUnit('GingerTemplateAst.pas');
    P.Targets.AddUnit('GingerTemplateParser.pas');
    P.Targets.AddUnit('GingerValue.pas');
    P.Targets.AddUnit('GingerContext.pas');
    P.Targets.AddUnit('GingerFilters.pas');
    P.Targets.AddUnit('GingerEval.pas');
    P.Targets.AddUnit('GingerRender.pas');
    P.Targets.AddUnit('GingerLoader.pas');
    P.Targets.AddUnit('GingerUtf8.pas');
    P.Targets.AddUnit('GingerGlobals.pas');
    P.Targets.AddUnit('GingerRtti.pas');

    Run;
  end;
end.
