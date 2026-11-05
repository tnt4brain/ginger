program GingerTests;

{$mode objfpc}{$H+}
{$apptype console}

uses
  {$ifdef windows}Windows,{$endif}
  consoletestrunner, TestGingerLexer, TestGingerExprLexer, TestGingerParser,
  TestGingerTemplateParser, TestGingerEval, TestGingerRender, TestGingerLoader,
  TestGingerRtti;

var
  Application: TTestRunner;

begin
  // Keep an unattended run from hanging on a Windows crash dialog (WER /
  // "close program") if a bug trips an access violation or a heap error:
  // let the process die and report to stderr/exit code instead of
  // blocking on a modal nobody is there to click.
  {$ifdef windows}
  SetErrorMode(SEM_FAILCRITICALERRORS or SEM_NOGPFAULTERRORBOX or SEM_NOOPENFILEERRORBOX);
  {$endif}
  Application := TTestRunner.Create(nil);
  Application.Initialize;
  Application.Run;
  Application.Free;
end.

