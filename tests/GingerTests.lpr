program GingerTests;

{$mode objfpc}{$H+}

uses
  consoletestrunner, TestGingerLexer, TestGingerExprLexer, TestGingerParser;

var
  Application: TTestRunner;

begin
  Application := TTestRunner.Create(nil);
  Application.Initialize;
  Application.Run;
  Application.Free;
end.

