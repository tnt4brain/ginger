unit TestGingerRender;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry,
  GingerValue, GingerContext, GingerTemplateAst, GingerTemplateParser,
  GingerFilters, GingerEval, GingerRender, GingerLoader;

type
  TTestGingerRender = class(TTestCase)
  private
    Ctx: TGingerContext;
    Dict: TGingerDictLoader;
    Env: TGingerEnvironment;
    function RenderOf(const Source: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    // Ported from Jinja's tests/test_core_tags.py.
    procedure TestForSimple;             // TestForLoop.test_simple
    procedure TestForElse;               // TestForLoop.test_else
    procedure TestForElseScopingItem;     // TestForLoop.test_else_scoping_item
    procedure TestForEmptyBlocks;         // TestForLoop.test_empty_blocks
    procedure TestUpstreamForLoopFilter;         // TestForLoop.test_loop_filter
    procedure TestUpstreamForLoopErrorsElseRendersLoopEmpty; // TestForLoop.test_loop_errors (2nd half)
    procedure TestForLoopFilterReferencingLoopGivesUndefinedNotUpstreamsRaise;
    procedure TestForLoopFilterInNestedLoopSeesOuterLoopVar;
    procedure TestForLoopFilterWithTupleUnpacking;
    procedure TestForLoopFilterMisparseRegressionNoLongerTreatsBareIfAsTernary;
    // ADR-0033: ported from Jinja's test_core_tags.py::TestForLoop.test_recursive.
    procedure TestUpstreamRecursiveFor;
    // ADR-0033: TestForLoop.test_recursive_lookaround.
    procedure TestUpstreamRecursiveForLookaround;
    // ADR-0033: a plain (non-recursive) "{% for %}" nested inside a
    // recursive one's body shadows the outer "loop" with its own, same
    // as any other nested for -- ground-truthed: calling the INNER
    // loop(...) raises the non-recursive error (it shadows, it isn't
    // merged with the outer recursive one), and its own loop.depth is 1
    // regardless of how deep the outer recursion currently is.
    procedure TestPlainForNestedInsideRecursiveForShadowsOuterLoop;
    // ADR-0033: depth/depth0 exist on every loop, not only a recursive
    // one's, and a non-recursive loop's own are always depth=1/depth0=0.
    procedure TestLoopDepthOnOrdinaryForIsOne;
    // ADR-0033: depth/depth0 on a recursive loop count recursion levels,
    // not plain loop-nesting (ported from TestForLoop.test_recursive_depth0
    // / test_recursive_depth, combined into one render).
    procedure TestUpstreamRecursiveForDepthCountsRecursionNotNesting;
    // ADR-0033: loop(x) on a *non-recursive* for's loop raises upstream's
    // exact message, not Ginger's generic "function calls are not
    // supported yet" -- ground-truthed via E:\Python.
    procedure TestCallingLoopOnNonRecursiveForRaisesUpstreamsMessage;
    // ADR-0033: an empty iterable at a leaf of the recursion triggers
    // *that level's* own else, same as a top-level empty for would --
    // ground-truthed: loop([]) renders the else body, not "".
    procedure TestRecursiveForEmptyChildRendersElseAtThatLevel;
    // ADR-0033: the for-tag's own lexical position governs escaping at
    // every recursion depth, immune to what a nested, literal
    // "{% autoescape %}" wrapping only a loop(...) *call site* is doing --
    // ground-truthed against real Jinja (two renders, outer true/wrap
    // false and outer false/wrap true, both showed the call-site wrap only
    // ever affects the *returned text*, never the deeper level's own
    // {{ }} output).
    procedure TestRecursiveForAutoescapeFollowsForTagNotCallSite;
    // ADR-0033: the depth cap (ADR-0011/0014) must fire for unbounded
    // recursive-for recursion too, same as it already does for macros --
    // and an ordinary (non-recursive) for nested nearby must not pay for
    // a guard that only belongs on the actual loop(...) re-entry.
    procedure TestRecursiveForBeyondDepthCapRaisesCleanly;
    procedure TestSuperWrapFollowsCallSiteAutoescape;
    procedure TestSuperWrapFollowsCallSiteAutoescapeMirror;
    procedure TestSelfBlockNameBasicSameTemplate;
    procedure TestSelfBlockNameAcrossExtends;
    procedure TestSelfBlockNameCrossBlockCall;
    procedure TestSelfBlockNameWithSuper;
    procedure TestSelfBlockNameMissingRaises;
    procedure TestSelfBlockNameArgumentsRaise;
    procedure TestSelfBlockNameRecursionCapRaisesCleanly;
    procedure TestSelfBlockNameDoesNotCrossInclude;
    procedure TestSelfBlockNameMacroSeesDefinitionSiteEvenInsideInclude;
    procedure TestSelfBlockNameImportedMacroSeesOwnModule;
    procedure TestSelfBlockNameCallerSeesCallSiteNotImportedMacro;
    procedure TestSelfBlockNameWrapFollowsCallSiteAutoescape;
    procedure TestSelfBlockNameWrapFollowsCallSiteAutoescapeMirror;
    procedure TestSelfBlockNameMacroCallDoubleEscapesLikeUpstream;
    procedure TestSelfBlockNameImportNamespaceDoesNotExposeSelf;
    procedure TestIfSimple;               // TestIfCondition.test_simple
    procedure TestIfElif;                 // TestIfCondition.test_elif
    procedure TestIfElse;                 // TestIfCondition.test_else
    procedure TestIfEmpty;                // TestIfCondition.test_empty
    procedure TestIfComplete;             // TestIfCondition.test_complete
    procedure TestMixedTextAndOutput;
    procedure TestTrailingNewlineStripped;
    // ADR-0037: the trailing-newline strip moved from the rendered
    // output to the template source, so it no longer eats a newline
    // that only *looks* trailing because TrimBlocks consumed the
    // source's own last line break during lexing.
    procedure TestTrailingNewlineStripIsSourceLevelNotOutputLevel;
    procedure TestTrailingNewlineStripDoesNotEatANewlineProducedByExpression;
    // TestSet.test_normal
    procedure TestSetNormal;
    // TestSet.test_block
    procedure TestSetBlock;
    // ADR-0050: tuple-target "{% set %}" -- ground-truthed against real
    // Jinja for each RHS shape it accepts/rejects.
    procedure TestSetTupleTargetFromTupleLiteral;
    procedure TestSetTupleTargetFromListExpr;
    procedure TestSetTupleTargetTooManyValuesRaises;
    procedure TestSetTupleTargetTooFewValuesRaises;
    procedure TestSetTupleTargetOnNonIterableRaises;
    // ADR-0050: a string or dict RHS unpacks per-character/per-key, the
    // same way GingerIterableToItems already coerces one for "{% for %}".
    procedure TestSetTupleTargetFromStringRhsUnpacksPerCharacter;
    procedure TestSetTupleTargetFromDictRhsUnpacksPerKeyInInsertionOrder;
    procedure TestSetTupleTargetFromStringRhsTooManyCharsRaises;
    procedure TestForTupleTargetOverDictUnpacksEachMultiCharKey;
    procedure TestForTupleTargetOverDictWithMismatchedKeyLengthRaises;
    // Set inside "if" leaks out (no new scope); set inside "for" does not.
    procedure TestSetLeaksFromIf;
    procedure TestSetDoesNotLeakFromFor;
    // TestWith.test_with
    procedure TestWith;
    // TestWith.test_with_argument_scoping
    procedure TestWithArgumentScoping;
    // Ported from Jinja's tests/test_inheritance.py.
    procedure TestIncludeBasic;
    procedure TestIncludeSharesCallerContext;
    procedure TestIncludeScopingDoesNotLeak;
    procedure TestIncludeMissingTemplateRaises;
    procedure TestExtendsOverridesOneBlock;
    procedure TestExtendsFallsBackToDefaultBlock;
    procedure TestExtendsDiscardsNonBlockContent;
    procedure TestExtendsMultiLevelChainNearestOverrideWins;
    procedure TestExtendsMustBeFirstTagIsAnError;
    procedure TestWhitespaceOnlyTextBeforeExtendsIsAllowed;
    procedure TestExtendsWithoutEnvironmentRaises;
    // ADR-0008: super() and nested block overrides.
    procedure TestExtendsBlockNestedInsideIf;
    procedure TestDuplicateBlockNameInIfElseRaises;
    procedure TestSuperCallsParentBlock;
    procedure TestSuperInMultiLevelChainResolvesToNextLink;
    procedure TestSuperComposesWithFilter;
    procedure TestSuperRaisesWithNoParentBlock;
    // ADR-0009: macros and import/from-import.
    procedure TestMacroCallWithDefault;
    procedure TestMacroPositionalAndKeywordArgsTogether;
    procedure TestMacroMissingRequiredArgRaises;
    procedure TestMacroUnknownKeywordArgRaises;
    procedure TestMacroTooManyPositionalArgsRaises;
    procedure TestMacroRecursion;
    procedure TestMacroSeesCallerScopeVariable;
    procedure TestLaterDefaultCanReferenceEarlierParam;
    procedure TestImportExposesMacroViaDottedAccess;
    procedure TestImportDoesNotLeakModuleText;
    procedure TestFromImportPlainName;
    procedure TestFromImportWithAlias;
    procedure TestFromImportUndefinedNameRaises;
    procedure TestImportModuleAttrUnderscoreNameIsUndefined;
    procedure TestImportModuleCallUnderscoreMacroRaises;
    procedure TestImportModuleUnderscoreSetVarIsUndefined;
    procedure TestPublicMacroStillCallsPrivateSiblingViaImport;
    procedure TestPublicMacroStillCallsPrivateSiblingViaFromImport;
    procedure TestFromImportSecondSegmentUnderscoreNameRaises;
    procedure TestImportedMacroSeesModuleLevelSetVariable;
    procedure TestImportedMacroParamShadowsModuleLevelSibling;
    procedure TestNestedImportKeepsInnerModulesOwnSiblingLookupViaImport;
    procedure TestNestedImportKeepsInnerModulesOwnSiblingLookupViaFromImport;
    // ADR-0010: {% call %}/caller(), and catch-all varargs/kwargs.
    procedure TestCallBlockBasic;
    procedure TestCallBlockWithParamPassedToBody;
    procedure TestCallerSeesCallSiteScopeNotMacroParams;
    procedure TestMacroVarargsCatchesExtraPositional;
    procedure TestMacroKwargsCatchesExtraKeyword;
    procedure TestMacroWithoutVarargsStillRaisesOnExtraPositional;
    procedure TestMacroWithoutKwargsStillRaisesOnUnknownKeyword;
    procedure TestCallBlockThroughImport;
    // ADR-0011: include/extends/import depth guard.
    procedure TestIncludeCycleRaisesCleanly;
    procedure TestExtendsCycleRaisesCleanly;
    procedure TestImportCycleRaisesCleanly;
    procedure TestRepeatedIncludeInLoopIsNotMistakenForACycle;
    // ADR-0012: nested blocks and the "scoped" modifier.
    procedure TestNestedBlockOverriddenThroughThreeLevelExtendsChain;
    procedure TestScopedBlockRendersSameAsPlainBlock;
    // ADR-0013: call() param defaults, nested call, set-block nested block.
    procedure TestCallerParamDefaultTakesEffect;
    procedure TestCallerMissingRequiredParamRaises;
    procedure TestNestedCallBlocksCompose;
    procedure TestBlockNestedInsideSetBlockFormOverriddenThroughExtends;
    // ADR-0014: bugfixes found by review.
    procedure TestSuperChainReachesBaseTemplateThroughNestedBlock;
    procedure TestCallerDoesNotLeakIntoPlainlyCalledMacro;
    procedure TestCallerAcceptsKeywordArguments;
    procedure TestMacroRecursionBeyondDepthCapRaisesCleanly;
    procedure TestMacroRecursionWellUnderDepthCapSucceeds;
    procedure TestMacroRecursionNearDepthCapThroughForWithFilterSucceeds;
    // Ported directly from Jinja's tests/test_core_tags.py /
    // test_inheritance.py (TestMacros/TestInheritance), as parity
    // checks against our ADR-0010..0014 implementation.
    procedure TestUpstreamThreeLevelSuperChain;
    procedure TestUpstreamCallerUndefinedWithoutCallBlock;
    procedure TestUpstreamCallBlockInsideFor;
    // ADR-0015: whitespace control threads through parsing/rendering
    // with no changes needed above the lexer.
    procedure TestWhitespaceControlInForLoopProducesNoStrayNewlines;
    // ADR-0016: a raising include/extends/import/macro/caller() path
    // must leave the shared Ctx exactly as it found it, so a reused
    // Ctx (e.g. one globals Ctx shared across requests) never carries
    // one failed render's stranded frames or loop/macro variables into
    // the next one.
    procedure TestRaisingPathsLeaveCtxCleanForReuse;
    procedure TestTopLevelBindingsDoNotSurviveBetweenSeparateRenders;
    // ADR-0018: a child's own top-level macro/import/from-import/set
    // survives {% extends %} discarding everything else.
    procedure TestChildsOwnMacroCallableFromBaseTemplateBody;
    procedure TestFromImportAfterExtendsUsableInsideBlock;
    procedure TestSetAfterExtendsVisibleToBaseTemplate;
    procedure TestNearestLevelsPreambleBindingWinsOverAnAncestors;
    // Ported from Jinja's tests/test_regression.py.
    procedure TestUpstreamBlockFormSetSurvivesExtends;
    procedure TestUpstreamSetAfterExtendsVisibleToAnIncludedTemplate;
    // Ported from Jinja's tests/test_inheritance.py::TestBugFix.
    procedure TestUpstreamFixedMacroScopingBug;
    // ADR-0019: loop.*, tuple unpacking, per-iteration scoping, dict
    // method calls. Ported from Jinja's tests/test_core_tags.py.
    procedure TestUpstreamForContextVars;
    procedure TestUpstreamForCycling;
    procedure TestUpstreamForLookaround;
    procedure TestUpstreamForScopedSpecialVar;
    procedure TestUpstreamForLoopElseHasNoLoopVar;
    procedure TestUpstreamForUnpacking;
    procedure TestUpstreamForIntendedScopingWithSet;
    procedure TestUpstreamForLoopVarNamedLoopIsUnassignable;
    // ADR-0020: TGingerCallableFunc returns a real TGingerValue, not
    // rendered text -- loop.cycle() hands back the original value
    // (provable only by doing further arithmetic on it, which a string
    // couldn't do), and loop.changed() needs an actual boolean, not the
    // string "False" (always truthy).
    procedure TestUpstreamForLoopChanged;
    procedure TestLoopChangedDiscriminatesFromAlwaysTruthyTextReturn;
    procedure TestLoopCycleReturnsOriginalValueNotText;
    // ADR-0019: a macro called from inside a "for" body must not see
    // the loop's ambient "loop" leak through (dynamic scoping, same
    // risk ADR-0014 fixed for caller/varargs/kwargs), *unless* it is
    // itself the caller()-body of a {% call %} made from inside that
    // same loop -- HideFramesAbove only hides up to the call site, so
    // the loop's own frame (below the call site) stays visible.
    procedure TestMacroCalledFromForBodyDoesNotSeeAmbientLoop;
    procedure TestCallerBodyFromInsideForBodyStillSeesLoop;
    // Ginger-specific: dict "method calls" (not in real Jinja, which
    // checks attributes before dict keys -- ADR-0019 documents this
    // key-first deviation).
    procedure TestDictItemsKeysValuesGet;
    procedure TestImportedMacroNamedItemsWinsOverDictItemsMethod;
    // ADR-0025 (closed-out gap): |first/|last on a dict return its
    // first/last key.
    procedure TestFirstLastOnDictReturnFirstLastKey;
    procedure TestFirstLastOnEmptyDictReturnUndefined;
    // ADR-0021: autoescape. Off by default (every test above runs with
    // it off, unchanged); these explicitly turn Ctx.Autoescape on.
    procedure TestAutoescapeEscapesPlainOutput;
    procedure TestAutoescapeEscapeFilterIsIdempotent;
    procedure TestAutoescapeMacroOutputIsNotDoubleEscaped;
    procedure TestAutoescapeMacroArgumentEscapesExactlyOnce;
    procedure TestAutoescapeCallerAndSuperOutputAreSafe;
    procedure TestAutoescapeBlockFormSetIsSafe;
    procedure TestAutoescapeConcatenationEscapesTheUnsafeSide;
    procedure TestConcatIgnoresSafetyWithAutoescapeOff;
    procedure TestAddAlwaysPropagatesSafetyRegardlessOfAutoescape;
    procedure TestAutoescapeUpperPreservesSafety;
    procedure TestAutoescapeLowerPreservesSafety;
    procedure TestAutoescapeJoinEscapesSeparatorAndItems;
    // ADR-0042: filters-parity group A -- Safe/autoescape interactions.
    procedure TestAutoescapeForceEscapeDoubleEscapesAlreadySafe;
    procedure TestAutoescapeReplaceSafeOldMatchesLiterally;
    procedure TestAutoescapeReplaceSafeNewEscapesWhenSubjectUnsafe;
    procedure TestAutoescapeReplaceSafeSubjectEscapesUnsafeNew;
    procedure TestAutoescapeReplacePlainEscapesAtOutputNotAtFilter;
    procedure TestReplaceCountLimitsOccurrencesAndNegativeMeansAll;
    procedure TestAutoescapeTrimCenterIndentTruncatePreserveSafety;
    procedure TestAutoescapeTruncateUnchangedSafeInputDoesNotDoubleEscape;
    procedure TestAutoescapeTagVolatile;
    procedure TestAutoescapeLiteralNestedInsideVolatileStaysVolatile;
    procedure TestAutoescapeTagRestoresFlagWhenBodyRaises;
    procedure TestNestedBlockInsideAutoescapeOverriddenThroughExtendsCallsSuper;
    procedure TestAutoescapeWrappingAChildsOverrideIsCollectedByExtends;
    procedure TestDuplicateBlockNameInsideAutoescapeRaises;
    procedure TestMacroInsideAutoescapeDoesNotSeeAmbientLoop;
    procedure TestIncludeInsideAutoescapeEscapes;
    procedure TestCallerInsideAutoescapeStillSeesLeakGuard;
    procedure TestAutoescapeTagDefinedOutsideCalledInsideUsesDefinitionSiteEscaping;
    procedure TestAutoescapeTagClosedForMacroDefinedOutsideCalledInsideFalseRegion;
    procedure TestAutoescapeTagClosedForChildBlockOverrideInsideFalseRegion;
    procedure TestAutoescapeTagClosedForCallerBodyInsideFalseRegion;
    procedure TestAutoescapeTagClosedForIncludeInsideFalseRegion;
    procedure TestAutoescapeIncludeResetsRuntimeTooNotJustLexical;
    procedure TestAutoescapeJoinInFalseRegionMacroEscapesWhenCalledFromTrueContext;
    procedure TestAutoescapeNonLiteralFlagMacroUsesCallSiteNotDefinitionSite;
    procedure TestAutoescapeImportClosedForFalseRegionWithExplicitCtxTrue;
    procedure TestEnvironmentDefaultAutoescapeAppliesPerRender;
    // Ported from Jinja's tests/test_ext.py::TestAutoEscape. Skips
    // test_nonvolatile/test_volatile, which both depend on the |xmlattr
    // filter Ginger doesn't have; TestAutoescapeTagVolatile above covers
    // the same "expression, not a literal" case without it.
    procedure TestUpstreamAutoescapeScopedSetting;
    procedure TestUpstreamAutoescapeScoping;
    procedure TestAutoescapeExactEntities;
    // Ported from Jinja's tests/test_filters.py.
    procedure TestUpstreamFilterEscape;
    procedure TestUpstreamFilterSafeUnderAutoescape;
    procedure TestUpstreamFilterJoin;
    procedure TestAutoescapeFirstDropsSafeOnStringButLastKeepsIt;
    // ADR-0025: string indexing/length/iteration/first/last are
    // codepoint-based, not byte-based.
    procedure TestUtf8LengthFirstLastOnCyrillicString;
    procedure TestUtf8IndexingOnCyrillicString;
    procedure TestUtf8ForLoopIteratesCodepoints;
    procedure TestUtf8LengthFirstLastOnAstralCodepoints;
    procedure TestUtf8LengthFirstLastOnDecomposedAccent;
    // ADR-0026: case mapping is codepoint-based via FPC's own
    // unicodedata unit (simple 1:1 mapping, not Unicode's
    // length-changing SpecialCasing rules).
    procedure TestUtf8UpperLowerOnCyrillicString;
    procedure TestUtf8UpperAppliesSpecialCasingForSharpS;
    procedure TestUtf8LowerAppliesSpecialCasingForDottedI;
    procedure TestTurkishLocaleDottedICapitalLowersWithoutExtraDot;
    procedure TestUtf8UpperLowerUseDefaultNotTurkishLocaleCasing;
    // ADR-0027: a deliberate Ginger-only extension, Ctx.Locale.
    procedure TestTurkishLocaleUpperLowerAppliesException;
    procedure TestTurkishLocaleDoesNotAffectOtherLetters;
    procedure TestEmptyLocaleStillUsesDefaultCasing;
    procedure TestTurkishLocaleCapitalIBeforeCombiningDotLowersWithoutTheDot;
    procedure TestAzeriLocaleIsAcceptedLikeTurkish;
    procedure TestLocaleWithRegionSubtagIsNormalized;
    procedure TestLocalePropagatesThroughImport;
    // ADR-0027: Lithuanian.
    procedure TestLithuanianLowerInsertsDotAboveBeforeAccent;
    procedure TestLithuanianLowerDoesNotInsertDotWithoutAFollowingAccent;
    procedure TestLithuanianPrecomposedAccentedCapitalILowersUnconditionally;
    procedure TestLithuanianUpperDeletesRedundantDotAboveAfterSoftDottedBase;
    procedure TestLithuanianOgonekLetterLowersWithDotUnderMoreAbove;
    procedure TestLithuanianUpperWithoutLtLocaleKeepsDotAbove;
    procedure TestUtf8InvalidByteIsPassedThroughAsOneUnit;
    procedure TestUtf8OverlongEncodingDoesNotBypassEscaping;
    procedure TestUtf8NonAsciiTemplateSourceLiteralIsCodepointAware;
    procedure TestIndexingPreservesSafeLikeLast;
    // ADR-0029: |title/|capitalize filters.
    procedure TestCapitalizeUppersFirstCharLowersRest;
    procedure TestTitleUppersFirstCharOfEachWord;
    procedure TestTitleSplitsOnHyphenAndBracketDelimiters;
    procedure TestCapitalizeUsesTrueTitlecaseForDigraph;
    procedure TestTitleUsesPlainUppercaseForDigraphNotTitlecase;
    procedure TestCapitalizePreservesSafeButTitleDropsIt;
    procedure TestCapitalizeAppliesLocaleToFirstChar;
    procedure TestCapitalizeOnEmptyStringReturnsEmpty;
    procedure TestTitleDoesNotTreatNonAsciiSpaceAsADelimiter;
    // ADR-0030: Greek final sigma and German sharp-s parity fixes.
    procedure TestLowerAppliesFinalSigmaAtWordEnd;
    procedure TestLowerGivesPlainSigmaAtWordStart;
    procedure TestLowerAppliesFinalSigmaBeforeNonCasedChar;
    procedure TestLowerSkipsCaseIgnorableWhenScanningForward;
    procedure TestTitleResetsFinalSigmaContextAtWordStart;
    procedure TestTurkishLocaleCapitalizeRemainderStillAppliesIBeforeDotException;
    procedure TestLithuanianLocaleCapitalizeRemainderStillInsertsDotAboveBeforeAccent;
    procedure TestCapitalizeAppliesFinalSigmaAcrossRemainder;
    procedure TestUpperExpandsSharpSToSS;
    procedure TestCapitalizeExpandsSharpSToSs;
    procedure TestLowerLeavesSharpSUnchanged;
    // ADR-0031: opt-in, deliberate divergences from Jinja2.
    procedure TestTitleWithTitlecaseWordsFlagUsesTrueTitlecaseForDigraph;
    procedure TestTitleWithTitlecaseWordsFlagExpandsSharpSLikeCapitalize;
    procedure TestTitleWithFlagOffStillExpandsSharpSLikeUpstream;
    procedure TestTitleWithTitlecaseWordsFlagAppliesFinalSigmaPerWord;
    procedure TestDutchLocaleTitleCapitalizesIJDigraphAtWordStart;
    procedure TestDutchLocaleTitleIsCaseInsensitiveOnTheIJDigraph;
    procedure TestDutchLocaleTitleAppliesIJRuleToEveryWord;
    procedure TestDutchLocaleTitleDoesNotCombineIJAcrossAHyphen;
    procedure TestDutchLocaleTitleDoesNotApplyIJRuleMidWord;
    procedure TestDutchLocaleDoesNotDoubleHandlePrecomposedIJDigraph;
    procedure TestDutchLocaleCapitalizeAppliesIJRuleToo;
    procedure TestTitlecaseWordsFlagWithoutDutchLocaleDoesNotApplyIJRule;
    procedure TestLocalePropagatesTitlecaseWordsThroughImport;
    // ADR-0038: globals (range/dict/cycler/joiner), ground-truthed
    // against a real jinja2 3.1.6 via E:\Python.
    procedure TestRangeTwoArgIteratesHalfOpenInterval;
    procedure TestRangeSingleArgStartsAtZero;
    procedure TestRangeNegativeStepCountsDown;
    procedure TestRangeZeroStepRaises;
    procedure TestRangeContextVarShadowsGlobal;
    procedure TestDictGlobalFromKeywordArgs;
    procedure TestDictGlobalCopiesAMappingArgument;
    procedure TestCyclerNextCyclesThroughItemsInOrder;
    procedure TestCyclerCurrentIsLiveNotASnapshotTakenAtCreation;
    procedure TestCyclerResetReturnsNoneAndRestartsPosition;
    procedure TestCyclerWithNoItemsRaises;
    procedure TestCyclerCurrentCalledExplicitlyRaises;
    procedure TestJoinerFirstCallIsEmptyThenReturnsSeparator;
    procedure TestJoinerDefaultSeparatorIsCommaSpace;
    procedure TestJoinerSafeSeparatorStaysSafeUnderAutoescape;
    procedure TestRangeIsDefined;
    procedure TestRangeAsAFirstClassValuePassedAround;
    procedure TestRangeDisplaysAsAPlainListNotUpstreamsRangeRepr;
    procedure TestRangeRejectsAFloatArgument;
    // ADR-0038: a module-level cycler exported through {% import %}/
    // {% from import %} must keep working after the module's own
    // throwaway render context is torn down -- caught by advisor before
    // this shipped as a real use-after-free risk (TGingerGlobalBinder
    // originally stored the Ctx live at cycler()-call time, which for a
    // module-level cycler is the import's own ModuleCtx, freed right
    // after rendering).
    procedure TestImportedModuleLevelCyclerSurvivesModuleCtxBeingFreed;
    procedure TestFromImportedModuleLevelCyclerSurvivesModuleCtxBeingFreed;
    procedure TestImportedCyclerFactoryCalledByImporterStillWorks;
    // ADR-0039: namespace() -- a real mutable-reference value, ground-
    // truthed against a real jinja2 3.1.6 (not from memory).
    procedure TestNamespaceSurvivesForLoop;
    procedure TestNamespaceSettingNewAttributeNotGivenAtConstruction;
    procedure TestNamespaceReadingUnsetAttributeIsUndefined;
    procedure TestNamespaceAccumulatesAcrossNestedForLoops;
    procedure TestNamespaceBlockFormSetOnAttribute;
    procedure TestNamespaceTwoInstancesAreIndependent;
    procedure TestNamespaceNestedAttributeTargetIsAParseError;
    procedure TestNamespaceSetAttributeOnNonNamespaceRaises;
    procedure TestNamespaceSetAttributeOnUnboundNameRaises;
    procedure TestNamespaceWithDoesNotScopeAttributeMutation;
    procedure TestNamespacePositionalMappingConstructor;
    procedure TestNamespaceRhsSelfReferenceWorks;
    procedure TestNamespaceIsTruthyEvenWhenEmpty;
    procedure TestNamespaceEqualityIsIdentityNotValue;
    procedure TestNamespaceReprFormat;
    procedure TestNamespaceIndexingFallsBackToAttributeAccess;
    // ADR-0039: a cycler/joiner/namespace built inside a shorter-lived
    // frame (a {% for %}/{% with %} body) must survive being stored
    // onto an outer namespace's attribute -- caught by advisor before
    // this shipped as a real use-after-free risk (the ADR-0038 Binder
    // was owned by whatever frame was innermost when cycler()/joiner()/
    // namespace() was resolved, which dangles the moment that inner
    // frame pops if the built object escapes onto something that
    // outlives it).
    procedure TestNamespaceAttributeSurvivesCreatingForFramePopping;
    procedure TestCyclerAssignedOntoNamespaceSurvivesCreatingWithFramePopping;
    procedure TestNamespaceExportedThroughImportSurvivesModuleCtxBeingFreed;
    procedure TestMacroMutatesPassedInNamespaceVisibleAfterCall;
    // ADR-0039: a Binder resolved during one render must NOT pile up
    // on a frame the CALLER pushed before that render even started
    // (Ctx.SetVar auto-pushes a persistent frame 0 the first time it's
    // called on an empty Ctx) -- caught by advisor before this shipped:
    // RenderOf always starts from a brand-new, frameless Ctx, so this
    // regression was invisible to every other test in this file.
    procedure TestGlobalBinderDoesNotAccumulateOnCallersPersistentFrame;
    procedure TestSelfReferentialNamespaceReprDoesNotRecurseForever;
    // ADR-0039: two more escape paths advisor found after the root-
    // ownership fix landed -- a cycler re-owned across an {% import %}/
    // {% from import %} boundary, and one passed into a macro, each
    // assigned onto a namespace from inside a shorter-lived frame than
    // their own creating one.
    procedure TestImportedCyclerAssignedOntoNamespaceSurvivesImportingForFramePopping;
    procedure TestCyclerPassedIntoMacroAndAssignedOntoNamespaceSurvivesMacroReturn;
    // ADR-0039: {% call %}'s caller() hides frames above the call site
    // (HideFramesAbove) while the macro runs -- these three pin that a
    // cycler created with GingerLookupGlobal INSIDE a macro body (not
    // passed in as an already-built argument) still survives the
    // macro's own frame popping, including through an import boundary
    // and with a caller-persistent frame 0 in play.
    procedure TestCyclerCreatedInlineInsideMacroAndAssignedOntoNamespaceSurvivesMacroReturn;
    procedure TestCyclerCreatedInsideImportedMacroAndAssignedOntoNamespaceSurvivesMacroReturn;
    procedure TestCyclerCreatedInsideImportedMacroSurvivesWithCallersPersistentFrame;
    // ADR-0040: verbatim ports from test_tests.py -- advisor asked for
    // these to actually run, not just be reasoned about against the
    // upstream source, before the ADR could claim "every case matches".
    procedure TestUpstreamEqualToTest;
    procedure TestUpstreamCompareAliasesTest;
    procedure TestUpstreamSameAsTest;
    procedure TestUpstreamSameAsNoParenForArg1;
    procedure TestUpstreamEscapedTest;
    procedure TestUpstreamGreaterThanTest;
    procedure TestUpstreamLessThanTest;
    procedure TestUpstreamInTest;
    // ADR-0041: a malformed-but-balanced-braces dict literal still
    // reaches the exact parser error path the earlier }}} lexer bug
    // used to route templates through; pins the leak fix at the
    // parser level, independent of the now-fixed lexer bug.
    procedure TestMalformedDictLiteralInsideIsTestRaisesWithoutLeaking;
    // ADR-0048: {% raw %} and {% filter %}.
    procedure TestRawTagRendersBodyUnparsed;
    procedure TestFilterBlockAppliesFilterToRenderedBodyText;
    procedure TestFilterBlockChainsFiltersLeftToRight;
    procedure TestFilterBlockFilterArgument;
    procedure TestFilterBlockResultWrittenRawNeverReescaped;
    procedure TestFilterBlockBodyExpressionsStillEscapeNormally;
    // ADR-0049: *args/**kwargs unpacking at a call site.
    procedure TestCallDynArgsUnpacksListIntoPositional;
    procedure TestCallDynArgsAppendsAfterExplicitPositional;
    procedure TestCallDynKwargsMergesIntoKeywordArgs;
    procedure TestCallDynArgsAndDynKwargsCombinedCatchAll;
    procedure TestCallDynArgsOnDictUnpacksKeys;
    procedure TestCallDynArgsOnStringUnpacksChars;
    procedure TestCallDynArgsOnUndefinedIsEmpty;
    procedure TestCallDynArgsOnNonIterableRaises;
    procedure TestCallDynKwargsOnNonMappingRaises;
    procedure TestCallDynKwargsDuplicateKeyRaises;
    procedure TestFilterCallSiteDynArgsUnpacking;
    procedure TestTestCallSiteDynArgsUnpacking;
    procedure TestWrapperMacroForwardsVarargsViaDynArgs;
    procedure TestWrapperMacroForwardsKwargsViaDynKwargs;
    // ADR-0051
    procedure TestPrintRendersSingleExpression;
    procedure TestPrintMultipleCommaSeparatedExpressionsConcatenateNoSeparator;
    procedure TestPrintTupleRendersAsTupleNotCommaConcatenation;
    procedure TestPrintBareRendersEmptyString;
    procedure TestPrintAutoescapesLikePlainOutput;
    procedure TestLipsumParagraphCountAndWordCountPerParagraph;
    procedure TestLipsumEachParagraphCapitalizedAndEndsWithFullStop;
    procedure TestLipsumNoAdjacentRepeatedWords;
    procedure TestLipsumEveryWordIsFromTheWordList;
    procedure TestLipsumHtmlTrueWrapsParagraphsAndEscapes;
    procedure TestLipsumHtmlFalseJoinsWithBlankLine;
    procedure TestLipsumZeroCountRendersEmpty;
    procedure TestLipsumKeywordArgumentsWork;
    procedure TestLipsumUnknownKeywordArgumentRaises;
    procedure TestLipsumTooManyPositionalArgumentsRaises;
  end;

implementation

type
  TTestStringArray = array of string;

// Mirrors Python's str.split() with no argument: splits on runs of
// whitespace, discarding empty results and leading/trailing
// whitespace -- used to compare against an upstream test's own
// ".split() == [...]" assertion without needing Ginger to match
// Jinja's exact whitespace output byte-for-byte.
function SplitOnWhitespace(const S: string): TTestStringArray;
var
  Words: TTestStringArray;
  Count, I, Start: Integer;
begin
  Words := nil;
  Count := 0;
  I := 1;
  while I <= Length(S) do
  begin
    while (I <= Length(S)) and (S[I] in [' ', #9, #10, #13]) do Inc(I);
    if I > Length(S) then Break;
    Start := I;
    while (I <= Length(S)) and not (S[I] in [' ', #9, #10, #13]) do Inc(I);
    SetLength(Words, Count + 1);
    Words[Count] := Copy(S, Start, I - Start);
    Inc(Count);
  end;
  Result := Words;
end;

// Splits S on every occurrence of the literal substring Sep (not a
// character set) -- used to split lipsum()'s "\n\n"-joined paragraphs,
// which SplitOnWhitespace can't do (it would also split each
// paragraph's own words apart).
function SplitOnSubstring(const S, Sep: string): TTestStringArray;
var
  Parts: TTestStringArray;
  Count, Start, P, I: Integer;
begin
  Parts := nil;
  Count := 0;
  Start := 1;
  repeat
    P := 0;
    for I := Start to Length(S) - Length(Sep) + 1 do
      if Copy(S, I, Length(Sep)) = Sep then
      begin
        P := I;
        Break;
      end;
    if P = 0 then
    begin
      SetLength(Parts, Count + 1);
      Parts[Count] := Copy(S, Start, Length(S) - Start + 1);
      Inc(Count);
      Break;
    end;
    SetLength(Parts, Count + 1);
    Parts[Count] := Copy(S, Start, P - Start);
    Inc(Count);
    Start := P + Length(Sep);
  until False;
  Result := Parts;
end;

function TTestGingerRender.RenderOf(const Source: string): string;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate(Source);
  try
    // Render-scoped frame, matching TGingerEnvironment.RenderTemplate
    // (ADR-0016 amendment) -- without it, a top-level {% macro %}/
    // {% set %} from one RenderOf call would outlive it on Ctx,
    // visible (and, once Nodes above is freed, dangling) to whatever
    // this test calls RenderOf with next.
    Ctx.PushFrame;
    try
      Result := GingerRenderTemplate(Nodes, Ctx);
    finally
      Ctx.PopFrame;
    end;
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerRender.SetUp;
begin
  GingerRegisterBuiltins;
  Ctx := TGingerContext.Create;
  Dict := TGingerDictLoader.Create;
  Env := TGingerEnvironment.Create;
  Env.Loader := @Dict.Load;
end;

procedure TTestGingerRender.TearDown;
begin
  Ctx.Free;
  Env.Free;
  Dict.Free;
end;

procedure TTestGingerRender.TestForSimple;
var
  Items: TGingerValueArray;
  I: Integer;
begin
  SetLength(Items, 10);
  for I := 0 to 9 do Items[I] := GingerInt(I);
  Ctx.SetVar('seq', GingerList(Items));
  AssertEquals('0123456789', RenderOf('{% for item in seq %}{{ item }}{% endfor %}'));
end;

procedure TTestGingerRender.TestForElse;
begin
  // seq is undefined -> treated as empty -> else branch runs.
  AssertEquals('...', RenderOf('{% for item in seq %}XXX{% else %}...{% endfor %}'));
end;

procedure TTestGingerRender.TestForElseScopingItem;
begin
  Ctx.SetVar('item', GingerInt(42));
  AssertEquals('42', RenderOf('{% for item in [] %}{% else %}{{ item }}{% endfor %}'));
end;

procedure TTestGingerRender.TestForEmptyBlocks;
begin
  AssertEquals('<>', RenderOf('<{% for item in seq %}{% else %}{% endfor %}>'));
end;

// ADR-0032. Upstream has no "range()" global (confirmed via grep); passed
// as the equivalent list through the context instead, same adaptation
// TestUpstreamForContextVars already uses elsewhere in this file.
procedure TTestGingerRender.TestUpstreamForLoopFilter;
var
  Items: TGingerValueArray;
  I: Integer;
begin
  SetLength(Items, 10);
  for I := 0 to 9 do Items[I] := GingerInt(I);
  Ctx.SetVar('seq', GingerList(Items));
  AssertEquals('[0][2][4][6][8]',
    RenderOf('{% for item in seq if item is even %}[{{ item }}]{% endfor %}'));
  // loop.index reflects the *filtered* sequence's position, not the
  // original one's -- ground-truthed against real Jinja (E:\Python).
  AssertEquals('[1:0][2:2][3:4][4:6][5:8]',
    RenderOf('{% for item in seq if item is even %}[{{ loop.index }}:{{ item }}]{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamForLoopErrorsElseRendersLoopEmpty;
begin
  // test_loop_errors's 2nd half, literally empty iterable: "{% for item in
  // [] %}...{% else %}{{ loop }}{% endfor %}" renders empty -- "{{ loop }}"
  // inside else, same as outside any for-loop at all, is Undefined, which
  // displays as "".
  AssertEquals('', RenderOf('{% for item in [] %}...{% else %}{{ loop }}{% endfor %}'));
  // The real discriminator (advisor-flagged: the test above never exercises
  // the *filter* pass at all, since its iterable is already empty before
  // any filtering happens): a non-empty iterable that the filter reduces
  // to zero items must *also* take the else branch, same as upstream
  // (ground-truthed via E:\Python). This also pins the filter pass's
  // scratch frame (ADR-0016 bug class) not leaking its binding of "item"
  // out into the surrounding scope -- "item" here resolves to the
  // pre-existing Ctx var set below, not to any item from the (fully
  // filtered-out) list.
  Ctx.SetVar('item', GingerInt(42));
  AssertEquals('42',
    RenderOf('{% for item in [1,2] if item > 5 %}x{% else %}{{ item }}{% endfor %}'));
end;

procedure TTestGingerRender.TestForLoopFilterReferencingLoopGivesUndefinedNotUpstreamsRaise;
begin
  // Deliberate, documented deviation (TGingerTplFor.Test's own doc
  // comment): real Jinja raises UndefinedError for
  // "{% for item in [1,2,3] if loop.index == 0 %}" (ground-truthed via
  // E:\Python), since "loop" genuinely doesn't exist in the filter-test's
  // scope. Ginger has no raising "Undefined" variant anywhere in the
  // project at all (every other Undefined access elsewhere is already
  // lenient), so "loop" there is plain Undefined -- "loop.index" is then
  // also Undefined, "== 0" is False, every item is filtered out, and the
  // template renders empty rather than raising.
  AssertEquals('', RenderOf('{% for item in [1,2,3] if loop.index == 0 %}x{% endfor %}'));
  // The assertion above also holds if "loop" were (wrongly) bound in the
  // filter-test scope and "loop.index == 0" just happened to be False for
  // every item -- it doesn't by itself prove "loop" is absent there.
  // Advisor-flagged discriminator: "loop is not defined" is true only when
  // "loop" is genuinely unbound; ground-truthed that real Jinja agrees
  // with Ginger here (no raise either, since "is defined"/"is not defined"
  // never raises even where other access would) -- this is parity, not a
  // deviation, unlike the case above.
  AssertEquals('123',
    RenderOf('{% for item in [1,2,3] if loop is not defined %}{{ item }}{% endfor %}'));
end;

procedure TTestGingerRender.TestForLoopFilterInNestedLoopSeesOuterLoopVar;
begin
  // The filter-test's scratch frame is nested *inside* the current Ctx,
  // not a detached one, so an *outer* for-loop's "loop" is still visible
  // from an inner loop's filter test -- only the inner loop's own "loop"
  // is absent there. Ground-truthed via E:\Python (upstream's test_frame
  // is likewise just frame.inner(), nested the same way).
  AssertEquals('2122',
    RenderOf('{% for a in [1,2] %}{% for b in [1,2] if loop.index == 2 %}' +
      '{{a}}{{b}}{% endfor %}{% endfor %}'));
end;

procedure TTestGingerRender.TestForLoopFilterWithTupleUnpacking;
var
  Pairs: TGingerValueArray;

  function Pair(A, B: Integer): TGingerValue;
  var
    P: TGingerValueArray;
  begin
    SetLength(P, 2);
    P[0] := GingerInt(A);
    P[1] := GingerInt(B);
    Result := GingerList(P);
  end;

begin
  SetLength(Pairs, 3);
  Pairs[0] := Pair(1, 2);
  Pairs[1] := Pair(3, 4);
  Pairs[2] := Pair(5, 6);
  Ctx.SetVar('items', GingerList(Pairs));
  AssertEquals('(3,4)(5,6)',
    RenderOf('{% for a, b in items if a > 1 %}({{a}},{{b}}){% endfor %}'));
end;

procedure TTestGingerRender.TestForLoopFilterMisparseRegressionNoLongerTreatsBareIfAsTernary;
begin
  // Before ADR-0032, the whole "[1,2,3] if item is odd" was parsed as one
  // condexpr *iterable*, evaluated once before the loop target "item" is
  // even bound (so "item is odd" saw item=Undefined, was False, and with
  // no "else" the whole iterable came out Undefined) -- this rendered ""
  // regardless of the body. The correct, upstream-matching output is
  // "[1][3]" (odd items only), ground-truthed via E:\Python.
  AssertEquals('[1][3]',
    RenderOf('{% for item in [1,2,3] if item is odd %}[{{ item }}]{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamRecursiveFor;
begin
  // test_core_tags.py::TestForLoop.test_recursive, ground-truthed via
  // E:\Python: seq=[{a:1,b:[{a:2},{a:3}]},{a:4,b:[{a:5},{a:6}]}].
  AssertEquals('[1<[2][3]>][4<[5][6]>]', RenderOf(
    '{% set seq = [{"a":1,"b":[{"a":2,"b":[]},{"a":3,"b":[]}]},' +
    '{"a":4,"b":[{"a":5,"b":[]},{"a":6,"b":[]}]}] %}' +
    '{% for item in seq recursive %}[{{ item.a }}' +
    '{% if item.b %}<{{ loop(item.b) }}>{% endif %}]{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamRecursiveForLookaround;
begin
  // test_core_tags.py::TestForLoop.test_recursive_lookaround,
  // ground-truthed via E:\Python (upstream's own doctest value did not
  // reproduce verbatim once actually run -- this is the real output):
  // seq=[{a:1,b:[{a:1},{a:2}]},{a:2,b:[{a:3},{a:4}]}].
  AssertEquals('[None.1.2][None.1.2][1.2.None][1.2.None][None.3.4][3.4.None]', RenderOf(
    '{% set seq = [{"a":1,"b":[{"a":1,"b":[]},{"a":2,"b":[]}]},' +
    '{"a":2,"b":[{"a":3,"b":[]},{"a":4,"b":[]}]}] %}' +
    '{% for item in seq recursive %}' +
    '[{{ loop.previtem.a if loop.previtem is defined else "None" }}.{{ item.a }}.' +
    '{{ loop.nextitem.a if loop.nextitem is defined else "None" }}]' +
    '{% if item.b %}{{ loop(item.b) }}{% endif %}{% endfor %}'));
end;

procedure TTestGingerRender.TestPlainForNestedInsideRecursiveForShadowsOuterLoop;
begin
  // Ground-truthed via E:\Python: a plain "{% for %}" inside a recursive
  // one's body shadows "loop" with its own (non-recursive) loop dict --
  // calling THAT one raises the non-recursive error exactly as if it
  // were the only loop in the template, and its own loop.depth is 1
  // regardless of the outer recursion's current depth.
  try
    RenderOf(
      '{% set tree = [{"t":"A","c":[]}] %}' +
      '{% for x in tree recursive %}' +
      '{% for y in [1] %}{{ loop(9) }}{% endfor %}' +
      '{% endfor %}');
    Fail('expected the inner (non-recursive) loop() call to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      AssertEquals('Ginger: The loop must have the ''recursive'' marker to be called recursively.',
        E.Message);
  end;
  AssertEquals('D1D1', RenderOf(
    '{% set tree = [{"t":"A","c":[{"t":"B","c":[]}]}] %}' +
    '{% for x in tree recursive %}' +
    '{% for y in [1] %}D{{ loop.depth }}{% endfor %}' +
    '{% if x.c %}{{ loop(x.c) }}{% endif %}' +
    '{% endfor %}'));
end;

procedure TTestGingerRender.TestLoopDepthOnOrdinaryForIsOne;
begin
  // Ground-truthed via E:\Python: an ordinary, non-recursive for's own
  // loop.depth is 1 (and depth0 is 0) too, not just a recursive one's.
  AssertEquals('0:1', RenderOf('{% for x in [1] %}{{ loop.depth0 }}:{{ loop.depth }}{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamRecursiveForDepthCountsRecursionNotNesting;
begin
  // test_core_tags.py::TestForLoop.test_recursive_depth0/test_recursive_depth,
  // ground-truthed via E:\Python and combined into one render here.
  AssertEquals('[0:1:1<[1:2:2][1:2:3]>][0:1:4<[1:2:5][1:2:6]>]', RenderOf(
    '{% set seq = [{"a":1,"b":[{"a":2,"b":[]},{"a":3,"b":[]}]},' +
    '{"a":4,"b":[{"a":5,"b":[]},{"a":6,"b":[]}]}] %}' +
    '{% for item in seq recursive %}[{{ loop.depth0 }}:{{ loop.depth }}:{{ item.a }}' +
    '{% if item.b %}<{{ loop(item.b) }}>{% endif %}]{% endfor %}'));
end;

procedure TTestGingerRender.TestCallingLoopOnNonRecursiveForRaisesUpstreamsMessage;
begin
  // Ground-truthed via E:\Python: TypeError, "The loop must have the
  // 'recursive' marker to be called recursively." -- not Ginger's
  // generic "function calls are not supported yet".
  try
    RenderOf('{% for x in [1,2] %}{{ loop(x) }}{% endfor %}');
    Fail('expected loop(x) on a non-recursive for to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      AssertEquals('Ginger: The loop must have the ''recursive'' marker to be called recursively.',
        E.Message);
  end;
end;

procedure TTestGingerRender.TestRecursiveForEmptyChildRendersElseAtThatLevel;
begin
  // Ground-truthed via E:\Python: '[AE]' -- upstream shares the SAME
  // buffer/else-handling between a recursive loop() call and the
  // top-level for (else_frame.buffer IS loop_frame.buffer), so
  // loop(x.c) with x.c=[] renders the ELSE text at that leaf, not "".
  AssertEquals('[AE]', RenderOf(
    '{% set tree = [{"t":"A","c":[]}] %}' +
    '{% for x in tree recursive %}[{{ x.t }}{{ loop(x.c) }}]{% else %}E{% endfor %}'));
end;

procedure TTestGingerRender.TestRecursiveForAutoescapeFollowsForTagNotCallSite;
begin
  // Ground-truthed via E:\Python with the for-tag's own site = true (the
  // outer Ctx.Autoescape here) and a nested, literal "{% autoescape
  // false %}" wrapping *only* the loop(x.c) call: result is
  // 'A&lt;li&gt;', not 'A<li>' -- the deeper level's own "{{ x.t }}"
  // still escapes per the for-tag's own (true) site, immune to the call
  // site's false wrapping; only the *returned text* crossing back
  // through "{{ loop(x.c) }}" at the call site would be affected, and
  // here it's already empty by the time that matters.
  Ctx.Autoescape := True;
  AssertEquals('A&lt;li&gt;', RenderOf(
    '{% set tree = [{"t":"A","c":[{"t":"<li>","c":[]}]}] %}' +
    '{% for x in tree recursive %}{{ x.t }}' +
    '{% autoescape false %}{{ loop(x.c) }}{% endautoescape %}{% endfor %}'));
end;

procedure TTestGingerRender.TestRecursiveForBeyondDepthCapRaisesCleanly;
begin
  // Same depth cap (ADR-0011/0014) macro recursion already relies on --
  // ground-truthed against real Jinja that unbounded recursive-for
  // recursion is a real possibility (a RecursionError there), so Ginger
  // must raise cleanly here too rather than overflowing the native stack.
  try
    // loop(...) fed the same never-shrinking argument every time, same
    // as the real, unbounded recursion a careless "{% set outer = loop %}"
    // template can produce upstream (confirmed: a genuine RecursionError
    // there, not a clean error -- Ginger's depth cap exists precisely so
    // this doesn't become an uncatchable native stack overflow here).
    RenderOf('{% for x in [{"t":"A"}] recursive %}{{ x.t }}{{ loop([{"t":"A"}]) }}{% endfor %}');
    Fail('expected a clean error for recursive-for recursion past the depth cap');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestIfSimple;
begin
  AssertEquals('...', RenderOf('{% if true %}...{% endif %}'));
end;

procedure TTestGingerRender.TestIfElif;
begin
  AssertEquals('...', RenderOf('{% if false %}XXX{% elif true %}...{% else %}XXX{% endif %}'));
end;

procedure TTestGingerRender.TestIfElse;
begin
  AssertEquals('...', RenderOf('{% if false %}XXX{% else %}...{% endif %}'));
end;

procedure TTestGingerRender.TestIfEmpty;
begin
  AssertEquals('[]', RenderOf('[{% if true %}{% else %}{% endif %}]'));
end;

procedure TTestGingerRender.TestIfComplete;
begin
  Ctx.SetVar('a', GingerInt(0));
  Ctx.SetVar('b', GingerBool(False));
  Ctx.SetVar('c', GingerInt(42));
  Ctx.SetVar('d', GingerFloat(42.0));
  AssertEquals('C', RenderOf('{% if a %}A{% elif b %}B{% elif c == d %}C{% else %}D{% endif %}'));
end;

procedure TTestGingerRender.TestMixedTextAndOutput;
begin
  Ctx.SetVar('name', GingerStr('World'));
  AssertEquals('Hello, World!', RenderOf('Hello, {{ name }}!'));
end;

procedure TTestGingerRender.TestTrailingNewlineStripped;
begin
  // Jinja's default keep_trailing_newline=False.
  AssertEquals('x', RenderOf('x' + #10));
end;

procedure TTestGingerRender.TestTrailingNewlineStripIsSourceLevelNotOutputLevel;
var
  Nodes: TGingerTplNodeArray;
  Result2: string;
begin
  // Jinja (trim_blocks=True): "{% for x in items %}\n{{ x }}\n{% endfor %}\n"
  // with items=['a', 'b'] renders 'a\nb\n' -- the newline right after
  // "{{ x }}" on each iteration is ordinary content, not the template's
  // own trailing line (TrimBlocks already consumed that one, right
  // after "{% for %}" and "{% endfor %}"'s own closers, during lexing).
  // Stripping the *rendered output's* trailing newline instead of the
  // *source's* would wrongly eat the last iteration's "\n" here, since
  // nothing but "{% endfor %}" (which produces no text of its own)
  // follows it.
  Ctx.SetVar('items', GingerList([GingerStr('a'), GingerStr('b')]));
  Nodes := GingerParseTemplate('{% for x in items %}' + #10 + '{{ x }}' + #10 +
    '{% endfor %}' + #10, True, False);
  try
    Ctx.PushFrame;
    try
      Result2 := GingerRenderTemplate(Nodes, Ctx);
    finally
      Ctx.PopFrame;
    end;
  finally
    FreeTplNodes(Nodes);
  end;
  AssertEquals('a' + #10 + 'b' + #10, Result2);
end;

procedure TTestGingerRender.TestTrailingNewlineStripDoesNotEatANewlineProducedByExpression;
begin
  // Jinja: "X{{ \"\n\" }}" renders 'X\n' -- a newline that an expression
  // itself produces is never eligible for the trailing-newline strip,
  // which only ever looks at the template *source's* own last line.
  AssertEquals('X' + #10, RenderOf('X{{ "\n" }}'));
end;

procedure TTestGingerRender.TestSetNormal;
begin
  AssertEquals('1', RenderOf('{% set foo = 1 %}{{ foo }}'));
end;

procedure TTestGingerRender.TestSetBlock;
begin
  AssertEquals('42', RenderOf('{% set foo %}42{% endset %}{{ foo }}'));
end;

procedure TTestGingerRender.TestSetTupleTargetFromTupleLiteral;
begin
  // Ground-truthed: {% set a, b = 1, 2 %}{{ a }}-{{ b }} renders '1-2'.
  AssertEquals('1-2', RenderOf('{% set a, b = 1, 2 %}{{ a }}-{{ b }}'));
end;

procedure TTestGingerRender.TestSetTupleTargetFromListExpr;
begin
  // Ground-truthed: a list literal unpacks the same way a bare tuple does.
  AssertEquals('1-2', RenderOf('{% set a, b = [1, 2] %}{{ a }}-{{ b }}'));
end;

procedure TTestGingerRender.TestSetTupleTargetTooManyValuesRaises;
begin
  // Ground-truthed: real Jinja raises "too many values to unpack" here.
  // Narrowly catches EGingerEvalError (a RENDER-time failure, from
  // BindForLoopTargets) -- not just any Exception, so a parser
  // regression that wrongly rejects this template at parse time would
  // show up as a test ERROR here, not a silent pass.
  try
    RenderOf('{% set a, b = 1, 2, 3 %}');
    Fail('expected unpacking 3 values into 2 names to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerEvalError do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestSetTupleTargetTooFewValuesRaises;
begin
  // Ground-truthed: real Jinja raises "not enough values to unpack" here.
  try
    RenderOf('{% set a, b = [1] %}');
    Fail('expected unpacking 1 value into 2 names to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerEvalError do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestSetTupleTargetOnNonIterableRaises;
begin
  // Ground-truthed: real Jinja raises "cannot unpack non-iterable int
  // object" here.
  try
    RenderOf('{% set a, b = 5 %}');
    Fail('expected unpacking a plain int into 2 names to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerEvalError do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestSetTupleTargetFromStringRhsUnpacksPerCharacter;
begin
  // Ground-truthed: {% set a, b = "xy" %}{{ a }}-{{ b }} -> 'x-y'
  // (per-Unicode-character, the same split "{% for %}" already uses).
  AssertEquals('x-y', RenderOf('{% set a, b = "xy" %}{{ a }}-{{ b }}'));
  AssertEquals('x-y-z', RenderOf('{% set a, b, c = "xyz" %}{{ a }}-{{ b }}-{{ c }}'));
end;

procedure TTestGingerRender.TestSetTupleTargetFromDictRhsUnpacksPerKeyInInsertionOrder;
begin
  // Ground-truthed: {% set a, b = {"x":1,"y":2} %} -> 'x-y' (keys, not
  // values, in insertion order -- {"y":1,"x":2} gives 'y-x').
  AssertEquals('x-y', RenderOf('{% set a, b = {"x": 1, "y": 2} %}{{ a }}-{{ b }}'));
  AssertEquals('y-x', RenderOf('{% set a, b = {"y": 1, "x": 2} %}{{ a }}-{{ b }}'));
end;

procedure TTestGingerRender.TestSetTupleTargetFromStringRhsTooManyCharsRaises;
begin
  // Ground-truthed: real Jinja raises "too many values to unpack" here
  // too -- a string RHS is subject to the same arity check as a list.
  try
    RenderOf('{% set a, b = "xyz" %}');
    Fail('expected unpacking a 3-character string into 2 names to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerEvalError do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestForTupleTargetOverDictUnpacksEachMultiCharKey;
begin
  // Ground-truthed: {% for a, b in {"xy":1,"ab":2} %} iterates the
  // dict's two KEYS ("xy", "ab"), and each key -- being itself a
  // 2-character string -- unpacks into (a, b) just like a tuple-target
  // "{% set %}"'s own string RHS does. Renders 'xy|ab|'.
  AssertEquals('xy|ab|', RenderOf(
    '{% for a, b in {"xy": 1, "ab": 2} %}{{ a }}{{ b }}|{% endfor %}'));
end;

procedure TTestGingerRender.TestForTupleTargetOverDictWithMismatchedKeyLengthRaises;
begin
  // Ground-truthed: a 3-character key ("xyz") can't unpack into 2 names.
  try
    RenderOf('{% for a, b in {"xyz": 1} %}{{ a }}{{ b }}{% endfor %}');
    Fail('expected unpacking a 3-character dict key into 2 names to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerEvalError do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestSetLeaksFromIf;
begin
  // "if" introduces no new scope: the set is visible after endif.
  AssertEquals('1', RenderOf('{% if true %}{% set x = 1 %}{% endif %}{{ x }}'));
end;

procedure TTestGingerRender.TestSetDoesNotLeakFromFor;
begin
  // "for" introduces a scope: the set does not survive past endfor.
  Ctx.SetVar('seq', GingerList([GingerInt(1)]));
  AssertEquals('', RenderOf('{% for i in seq %}{% set x = 1 %}{% endfor %}{{ x }}'));
end;

procedure TTestGingerRender.TestWith;
begin
  AssertEquals('42 = 23', RenderOf('{% with a=42, b=23 %}{{ a }} = {{ b }}{% endwith %}'));
  // The bindings do not survive past endwith.
  AssertEquals(' = ', RenderOf('{% with a=42, b=23 %}{% endwith %}{{ a }} = {{ b }}'));
end;

procedure TTestGingerRender.TestWithArgumentScoping;
begin
  Ctx.SetVar('e', GingerStr('E'));
  AssertEquals('1 = 2 = 2 = E = 5', RenderOf(
    '{% with a=1, b=2, c=b, d=e, e=5 %}{{ a }} = {{ b }} = {{ c }} = {{ d }} = {{ e }}{% endwith %}'));
end;

procedure TTestGingerRender.TestIncludeBasic;
begin
  Dict.SetTemplate('main.txt', '{% include "greeting.txt" %}');
  Dict.SetTemplate('greeting.txt', 'Hello!');
  AssertEquals('Hello!', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestIncludeSharesCallerContext;
begin
  Dict.SetTemplate('main.txt', '{% include "partial.txt" %}');
  Dict.SetTemplate('partial.txt', 'Hello, {{ name }}!');
  Ctx.SetVar('name', GingerStr('World'));
  AssertEquals('Hello, World!', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestIncludeScopingDoesNotLeak;
begin
  Dict.SetTemplate('main.txt', '{% include "partial.txt" %}{{ x }}');
  Dict.SetTemplate('partial.txt', '{% set x = 1 %}');
  AssertEquals('', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestIncludeMissingTemplateRaises;
begin
  Dict.SetTemplate('main.txt', '{% include "nope.txt" %}');
  try
    Env.RenderTemplate('main.txt', Ctx);
    Fail('expected EGingerTemplateNotFound for a missing included template');
  except
    on E: EGingerTemplateNotFound do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestExtendsOverridesOneBlock;
begin
  Dict.SetTemplate('base.txt',
    '[{% block title %}Default Title{% endblock %}] [{% block body %}Default Body{% endblock %}]');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block title %}Child Title{% endblock %}');
  AssertEquals('[Child Title] [Default Body]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestExtendsFallsBackToDefaultBlock;
begin
  Dict.SetTemplate('base.txt', '{% block body %}Default{% endblock %}');
  Dict.SetTemplate('child.txt', '{% extends "base.txt" %}');
  AssertEquals('Default', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestExtendsDiscardsNonBlockContent;
begin
  Dict.SetTemplate('base.txt', '[{% block body %}Default{% endblock %}]');
  // Text and output outside any block, in a template that extends, never
  // reach the rendered output (ADR-0007).
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}this text is never rendered{{ 1 / 0 }}' +
    '{% block body %}Override{% endblock %}');
  AssertEquals('[Override]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestExtendsMultiLevelChainNearestOverrideWins;
begin
  Dict.SetTemplate('base.txt',
    '[{% block a %}A-base{% endblock %}] [{% block b %}B-base{% endblock %}]');
  Dict.SetTemplate('mid.txt',
    '{% extends "base.txt" %}{% block a %}A-mid{% endblock %}{% block b %}B-mid{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "mid.txt" %}{% block a %}A-child{% endblock %}');
  // "a" is overridden at the child level (nearest wins over mid's own
  // override); "b" is not touched by the child, so mid's override stands.
  AssertEquals('[A-child] [B-mid]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestExtendsMustBeFirstTagIsAnError;
begin
  try
    GingerParseTemplate('x{% extends "base.txt" %}');
    Fail('expected a parse error when "extends" is not the first tag');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestWhitespaceOnlyTextBeforeExtendsIsAllowed;
begin
  // Real Jinja allows a leading newline/indentation before {% extends %}
  // (common when the tag sits on its own source line) -- only genuine
  // non-whitespace content before it is rejected.
  Dict.SetTemplate('base.txt', '[{% block body %}Default{% endblock %}]');
  Dict.SetTemplate('child.txt', #10 + '  {% extends "base.txt" %}');
  AssertEquals('[Default]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestExtendsWithoutEnvironmentRaises;
var
  Nodes: TGingerTplNodeArray;
begin
  Nodes := GingerParseTemplate('{% extends "base.txt" %}');
  try
    try
      GingerRenderTemplate(Nodes, Ctx); // no Lookup
      Fail('expected an error for {% extends %} with no environment');
    except
      on E: EAssertionFailedError do raise;
      on E: Exception do
        ; // expected
    end;
  finally
    FreeTplNodes(Nodes);
  end;
end;

procedure TTestGingerRender.TestExtendsBlockNestedInsideIf;
begin
  Dict.SetTemplate('base.txt', '[{% block body %}Default{% endblock %}]');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% if true %}{% block body %}Nested{% endblock %}{% endif %}');
  AssertEquals('[Nested]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestDuplicateBlockNameInIfElseRaises;
begin
  // Real Jinja raises "block 'name' defined twice" at compile time for
  // any template with the same block name twice, including split
  // across an if/else, since it never evaluates which branch would
  // run -- ADR-0008 originally assumed the opposite ("first wins"),
  // unchecked against upstream; corrected by ADR-0017.
  Dict.SetTemplate('base.txt', '[{% block body %}Default{% endblock %}]');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}' +
    '{% if false %}{% block body %}FromIf{% endblock %}' +
    '{% else %}{% block body %}FromElse{% endblock %}{% endif %}');
  try
    Env.RenderTemplate('child.txt', Ctx);
    Fail('expected a "block defined twice" error for the child''s own duplicate');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;

  // Same check applies to a standalone template that never extends
  // anything -- this is the case ADR-0014's RegisterOwnBlocks actually
  // got wrong: without this check, it would silently always render
  // "A" here regardless of which branch's condition is true.
  try
    RenderOf('{% if false %}{% block x %}A{% endblock %}{% else %}{% block x %}B{% endblock %}{% endif %}');
    Fail('expected a "block defined twice" error for the standalone duplicate');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestSuperCallsParentBlock;
begin
  Dict.SetTemplate('base.txt', '{% block body %}Base{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block body %}Child+{{ super() }}{% endblock %}');
  AssertEquals('Child+Base', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSuperInMultiLevelChainResolvesToNextLink;
begin
  Dict.SetTemplate('base.txt', '{% block body %}Base{% endblock %}');
  Dict.SetTemplate('mid.txt',
    '{% extends "base.txt" %}{% block body %}Mid+{{ super() }}{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "mid.txt" %}{% block body %}Child+{{ super() }}{% endblock %}');
  // Each super() resolves to the *next* link in the chain, not straight
  // to the base: child's super() reaches mid's override, whose own
  // super() then reaches base's own content.
  AssertEquals('Child+Mid+Base', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSuperComposesWithFilter;
begin
  Dict.SetTemplate('base.txt', '{% block body %}base{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block body %}{{ super()|upper }}{% endblock %}');
  // super() is a real value flowing through normal evaluation, not a
  // text-substitution special case -- it composes with filters.
  AssertEquals('BASE', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSuperWrapFollowsCallSiteAutoescape;
begin
  // ADR-0034: super()/self.a()'s wrap reads Ctx.Autoescape (the call
  // site's live, dynamic field), matching upstream's
  // BlockReference.__call__ (ADR-0024). This particular shape does
  // NOT by itself discriminate that from a BlockBaseline-pinned wrap:
  // the call site is inside a nested {% autoescape false %}, so the
  // output site never escapes regardless of the Safe flag either
  // mechanism would produce. Its Mirror below (nested autoescape
  // *true*, BlockBaseline False) does discriminate -- a pinned wrap
  // would mark the result not-Safe and the true output site would
  // re-escape it; see TestSelfBlockNameMacroCallDoubleEscapesLikeUpstream
  // for a second, independent discriminator.
  Ctx.Autoescape := True;
  Dict.SetTemplate('base.txt', '{% block a %}<b>{{ "<u>" }}{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block a %}{% autoescape false %}{{ super() }}{% endautoescape %}{% endblock %}');
  AssertEquals('<b>&lt;u&gt;', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSuperWrapFollowsCallSiteAutoescapeMirror;
begin
  Ctx.Autoescape := False;
  Dict.SetTemplate('base.txt', '{% block a %}<b>{{ "<u>" }}{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block a %}{% autoescape true %}{{ super() }}{% endautoescape %}{% endblock %}');
  AssertEquals('<b><u>', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSelfBlockNameBasicSameTemplate;
begin
  AssertEquals('AA', RenderOf('{% block a %}A{% endblock %}{{ self.a() }}'));
end;

procedure TTestGingerRender.TestSelfBlockNameAcrossExtends;
begin
  // self.a() called from an *unoverridden, inherited* block (b) still
  // resolves to the final, most-derived override of a, not base's own.
  Dict.SetTemplate('base.txt',
    '{% block a %}Base{% endblock %}{% block b %}B:{{ self.a() }}{% endblock %}');
  Dict.SetTemplate('child.txt', '{% extends "base.txt" %}{% block a %}Child{% endblock %}');
  AssertEquals('ChildB:Child', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSelfBlockNameCrossBlockCall;
begin
  AssertEquals('AB-A',
    RenderOf('{% block a %}A{% endblock %}{% block b %}B-{{ self.a() }}{% endblock %}'));
end;

procedure TTestGingerRender.TestSelfBlockNameWithSuper;
begin
  // self.a() (called from the unrelated block b) re-enters a's own
  // final override from the top, same chain super() (called from
  // inside a's own override) walks one link further out -- the two
  // coexist without interfering with each other.
  Dict.SetTemplate('base.txt', '{% block a %}Base{% endblock %}{% block b %}{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block a %}Child+{{ super() }}{% endblock %}' +
    '{% block b %}B:{{ self.a() }}{% endblock %}');
  AssertEquals('Child+BaseB:Child+Base', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSelfBlockNameMissingRaises;
begin
  // Falls through to GingerEval.pas's existing generic "function calls
  // are not supported yet" error with zero extra code (ground-truthed:
  // upstream raises UndefinedError, "has no attribute"; Ginger has no
  // raising-Undefined anywhere, so this just pins that it raises).
  try
    RenderOf('{% block a %}A{% endblock %}{{ self.nope() }}');
    Fail('expected an error for self.nope() on a template with no block named nope');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestSelfBlockNameArgumentsRaise;
begin
  // Ground-truthed: self.a(1,2) and self.a(x=3) both raise upstream
  // (BlockReference.__call__ takes no arguments at all).
  try
    RenderOf('{% block a %}A{% endblock %}{{ self.a(1) }}');
    Fail('expected an error for self.a() called with a positional argument');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerEvalError do
      ; // expected
  end;
  try
    RenderOf('{% block a %}A{% endblock %}{{ self.a(x=3) }}');
    Fail('expected an error for self.a() called with a keyword argument');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerEvalError do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestSelfBlockNameRecursionCapRaisesCleanly;
begin
  // Same depth cap (ADR-0011/0014) macro/recursive-for recursion
  // already relies on -- ground-truthed against real Jinja that
  // "{% block a %}{{ self.a() }}{% endblock %}" is a real, unbounded
  // recursion hazard (a bare RecursionError there). The guard
  // (Ctx.PushLoad/PopLoad around the self-callable's own re-entry)
  // must stay in place -- not mutation-tested by removing it, since
  // that would crash the test runner with a native stack overflow.
  try
    RenderOf('{% block a %}{{ self.a() }}{% endblock %}');
    Fail('expected a clean error for self.a() recursion past the depth cap');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestSelfBlockNameDoesNotCrossInclude;
begin
  // Ground-truthed: an {% include %}'d template's own "self" sees
  // only its own blocks, never the includer's -- self.a() inside
  // included.txt (which defines no block named a) raises, exactly
  // like TestSelfBlockNameMissingRaises above.
  Dict.SetTemplate('includer.txt',
    '{% block a %}INCLUDER-A{% endblock %}{% include "included.txt" %}');
  Dict.SetTemplate('included.txt', '{{ self.a() }}');
  try
    Env.RenderTemplate('includer.txt', Ctx);
    Fail('expected an error: included.txt has no block named a of its own');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestSelfBlockNameMacroSeesDefinitionSiteEvenInsideInclude;
begin
  // A same-template macro's self.a() is lexically bound to its own
  // defining module's blocks (ADR-0034's UsesSelf/SelfVal capture),
  // even when the macro is called from deep inside an {% include %}
  // whose own, include-scoped "self" (see the test above) has nothing
  // to do with it.
  Dict.SetTemplate('macbase.txt',
    '{% macro m() %}{{ self.a() }}{% endmacro %}{% block a %}MACBASE-A{% endblock %}');
  Dict.SetTemplate('includer3.txt',
    '{% import "macbase.txt" as mac %}{% block a %}INCLUDER3-A{% endblock %}{% include "middle.txt" %}');
  Dict.SetTemplate('middle.txt', '{{ mac.m() }}');
  AssertEquals('INCLUDER3-AMACBASE-A', Env.RenderTemplate('includer3.txt', Ctx));
end;

procedure TTestGingerRender.TestSelfBlockNameImportedMacroSeesOwnModule;
begin
  Dict.SetTemplate('macbase.txt',
    '{% macro m() %}{{ self.a() }}{% endmacro %}{% block a %}MACBASE-A{% endblock %}');
  Dict.SetTemplate('includer2.txt',
    '{% import "macbase.txt" as mac %}{% block a %}INCLUDER2-A{% endblock %}{{ mac.m() }}');
  AssertEquals('INCLUDER2-AMACBASE-A', Env.RenderTemplate('includer2.txt', Ctx));
end;

procedure TTestGingerRender.TestSelfBlockNameCallerSeesCallSiteNotImportedMacro;
begin
  // ADR-0034: no change needed to TGingerCallerCallable -- its
  // existing HideFramesAbove(CallSiteDepth) mechanism (ADR-0014)
  // already hides the invoked macro's own frame, where its UsesSelf
  // binding lives, so the caller() body's self.a() falls straight
  // through to the call site's own "self" instead. Ground-truthed:
  // wrap()'s own self.modblock() still sees MOD's module, while the
  // caller() body (written at the call site, in main) sees MAIN's.
  Dict.SetTemplate('mod.txt',
    '{% macro wrap() %}{{ self.modblock() }}-{{ caller() }}{% endmacro %}' +
    '{% block modblock %}MODBLOCK{% endblock %}');
  Dict.SetTemplate('main.txt',
    '{% import "mod.txt" as mod %}{% block a %}MAIN-A{% endblock %}' +
    '{% call mod.wrap() %}{{ self.a() }}{% endcall %}');
  AssertEquals('MAIN-AMODBLOCK-MAIN-A', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestSelfBlockNameWrapFollowsCallSiteAutoescape;
begin
  // The self.a() mirror of TestSuperWrapFollowsCallSiteAutoescape --
  // same GingerTextResult-based wrap, same mechanism, reused as-is
  // (ADR-0034 needed no dedicated "wrap while still pinned" step the
  // way ADR-0033's RenderForLevel did). Called from the *unrelated*
  // block b, not from inside a's own override -- self.a() calling
  // itself, from a, would be unbounded recursion (ground-truthed: a
  // real RecursionError upstream), a different hazard already covered
  // by TestSelfBlockNameRecursionCapRaisesCleanly above.
  Ctx.Autoescape := True;
  Dict.SetTemplate('base.txt', '{% block a %}<b>{{ "<u>" }}{% endblock %}{% block b %}{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block b %}{% autoescape false %}{{ self.a() }}{% endautoescape %}{% endblock %}');
  AssertEquals('<b>&lt;u&gt;<b>&lt;u&gt;', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSelfBlockNameWrapFollowsCallSiteAutoescapeMirror;
begin
  Ctx.Autoescape := False;
  Dict.SetTemplate('base.txt', '{% block a %}<b>{{ "<u>" }}{% endblock %}{% block b %}{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block b %}{% autoescape true %}{{ self.a() }}{% endautoescape %}{% endblock %}');
  AssertEquals('<b><u><b><u>', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSelfBlockNameMacroCallDoubleEscapesLikeUpstream;
begin
  // The shape that tells GingerTextResult's dynamic-field wrap apart
  // from BOTH wrong alternatives on an *observable difference in the
  // number of escape passes*, not just which output region happens
  // not to escape at all: m() is defined (LexicalMode captured) under
  // Ctx.Autoescape := True, then called from inside
  // {% autoescape false %}. self.a() inside m() renders block a's
  // "<u>" per BlockBaseline (True) -- escaped once, to "&lt;u&gt;" --
  // then GingerTextResult reads the call site's live dynamic field
  // (False, since m() is called from inside the false region) and
  // marks it NOT Safe; m()'s own {{ self.a() }} output site is pinned
  // to m()'s LexicalMode (True), so it escapes the already-escaped
  // text a second time. Ground-truthed: upstream really does
  // double-escape here too (BlockReference.__call__ reads the live
  // context.eval_ctx.autoescape, same mechanism). Mutation-confirmed
  // against the full TTestGingerRender suite that this test (unlike
  // its Mirror sibling above) is the one that catches reading
  // Ctx.EffectiveAutoescape *after* RenderCurrent's lexical pin is
  // released instead of GingerTextResult's live Ctx.Autoescape -- a
  // BlockBaseline-pinned wrap fails both this test and the Mirror, and
  // only those two, in the same full-suite run.
  Ctx.Autoescape := True;
  AssertEquals('&lt;u&gt;&amp;lt;u&amp;gt;',
    RenderOf('{% macro m() %}{{ self.a() }}{% endmacro %}{% block a %}{{ "<u>" }}{% endblock %}' +
             '{% autoescape false %}{{ m() }}{% endautoescape %}'));
end;

procedure TTestGingerRender.TestSelfBlockNameImportNamespaceDoesNotExposeSelf;
begin
  // ImportModuleNamespace filters the 'self' key GingerRenderTemplate's
  // own entry binds into frame 0 (the same frame DumpFrame(0) harvests)
  // out of the returned namespace. "ns.self is defined" alone wouldn't
  // catch a missing filter here -- the finally block in
  // GingerRenderTemplate rebinds 'self' back to whatever it was before
  // (Undefined, for a fresh ModuleCtx) after DumpFrame(0) has already
  // run, so a spurious key would still show up as Undefined either
  // way. Iterating the namespace's own keys is what actually tells the
  // two apart.
  Dict.SetTemplate('macbase.txt',
    '{% macro m() %}{{ self.a() }}{% endmacro %}{% block a %}MACBASE-A{% endblock %}');
  Dict.SetTemplate('includer4.txt',
    '{% import "macbase.txt" as mac %}{% for k in mac %}{{ k }},{% endfor %}');
  AssertEquals('m,', Env.RenderTemplate('includer4.txt', Ctx));
end;

procedure TTestGingerRender.TestSuperRaisesWithNoParentBlock;
begin
  Dict.SetTemplate('base.txt', '{% block body %}{{ super() }}{% endblock %}');
  try
    Env.RenderTemplate('base.txt', Ctx);
    Fail('expected an error calling super() with no parent block');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestMacroCallWithDefault;
begin
  AssertEquals('Hello, World!',
    RenderOf('{% macro greet(name="World") %}Hello, {{ name }}!{% endmacro %}{{ greet() }}'));
  AssertEquals('Hello, Ginger!',
    RenderOf('{% macro greet(name="World") %}Hello, {{ name }}!{% endmacro %}{{ greet("Ginger") }}'));
end;

procedure TTestGingerRender.TestMacroPositionalAndKeywordArgsTogether;
begin
  AssertEquals('1-2-3', RenderOf(
    '{% macro f(a, b, c=3) %}{{ a }}-{{ b }}-{{ c }}{% endmacro %}{{ f(1, b=2) }}'));
end;

procedure TTestGingerRender.TestMacroMissingRequiredArgRaises;
begin
  try
    RenderOf('{% macro f(a) %}{{ a }}{% endmacro %}{{ f() }}');
    Fail('expected an error for a missing required macro argument');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestMacroUnknownKeywordArgRaises;
begin
  try
    RenderOf('{% macro f(a) %}{{ a }}{% endmacro %}{{ f(a=1, zzz=2) }}');
    Fail('expected an error for an unknown macro keyword argument');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestMacroTooManyPositionalArgsRaises;
begin
  try
    RenderOf('{% macro f(a) %}{{ a }}{% endmacro %}{{ f(1, 2) }}');
    Fail('expected an error for too many positional macro arguments');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestMacroRecursion;
begin
  AssertEquals('3,2,1,', RenderOf(
    '{% macro countdown(n) %}' +
    '{% if n > 0 %}{{ n }},{{ countdown(n - 1) }}{% endif %}' +
    '{% endmacro %}{{ countdown(3) }}'));
end;

procedure TTestGingerRender.TestMacroSeesCallerScopeVariable;
begin
  // Documented, deliberate deviation from Jinja (ADR-0009, 3): Ginger
  // macros get dynamic scope, so an ambient caller variable is visible
  // even though real Jinja would see it as undefined here.
  Ctx.SetVar('ambient', GingerStr('from caller'));
  AssertEquals('from caller', RenderOf(
    '{% macro f() %}{{ ambient }}{% endmacro %}{{ f() }}'));
end;

procedure TTestGingerRender.TestLaterDefaultCanReferenceEarlierParam;
begin
  AssertEquals('1-1', RenderOf(
    '{% macro f(a, b=a) %}{{ a }}-{{ b }}{% endmacro %}{{ f(1) }}'));
end;

procedure TTestGingerRender.TestImportExposesMacroViaDottedAccess;
begin
  Dict.SetTemplate('forms.txt', '{% macro input(name) %}<input name="{{ name }}">{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "forms.txt" as forms %}{{ forms.input("user") }}');
  AssertEquals('<input name="user">', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestImportDoesNotLeakModuleText;
begin
  Dict.SetTemplate('forms.txt', 'this text is never rendered{% macro input() %}X{% endmacro %}');
  Dict.SetTemplate('main.txt', '[{% import "forms.txt" as forms %}{{ forms.input() }}]');
  AssertEquals('[X]', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestFromImportPlainName;
begin
  Dict.SetTemplate('forms.txt', '{% macro input(name) %}<input name="{{ name }}">{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% from "forms.txt" import input %}{{ input("user") }}');
  AssertEquals('<input name="user">', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestFromImportWithAlias;
begin
  Dict.SetTemplate('forms.txt', '{% macro input(name) %}<input name="{{ name }}">{% endmacro %}');
  Dict.SetTemplate('main.txt',
    '{% from "forms.txt" import input as my_input %}{{ my_input("user") }}');
  AssertEquals('<input name="user">', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestFromImportUndefinedNameRaises;
begin
  Dict.SetTemplate('forms.txt', '{% macro input(name) %}X{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% from "forms.txt" import textarea %}');
  try
    Env.RenderTemplate('main.txt', Ctx);
    Fail('expected an error importing a name the module never defines');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestImportModuleAttrUnderscoreNameIsUndefined;
begin
  // ADR-0035: ground-truthed -- "{{ mod._x }}" (plain attribute read,
  // not a call) is silent Undefined upstream, renders empty; it does
  // NOT raise by itself.
  Dict.SetTemplate('mod.txt', '{% macro _m() %}X{% endmacro %}{% set _x = 5 %}');
  Dict.SetTemplate('main.txt', '{% import "mod.txt" as mod %}[{{ mod._x }}]');
  AssertEquals('[]', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestImportModuleCallUnderscoreMacroRaises;
begin
  // ground-truthed: "mod._m()" raises upstream (attribute access
  // returns Undefined, then calling Undefined raises "not callable").
  Dict.SetTemplate('mod.txt', '{% macro _m() %}X{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "mod.txt" as mod %}{{ mod._m() }}');
  try
    Env.RenderTemplate('main.txt', Ctx);
    Fail('expected an error calling an underscore-prefixed name through an imported module');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestImportModuleUnderscoreSetVarIsUndefined;
begin
  // the rule applies uniformly to all top-level bindings, not just
  // macros -- a {% set %} variable is hidden the same way.
  Dict.SetTemplate('mod.txt', '{% set _secret = "hidden" %}');
  Dict.SetTemplate('main.txt', '{% import "mod.txt" as mod %}[{{ mod._secret }}]');
  AssertEquals('[]', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestPublicMacroStillCallsPrivateSiblingViaImport;
begin
  // ground-truthed upstream: '[H]' -- a public macro calling a private
  // sibling by its unqualified name is the whole *point* of the
  // underscore convention. ADR-0036 closes the gap ADR-0035 found:
  // an imported macro's own frame is now seeded with its defining
  // module's full (unfiltered) namespace before its body runs, so a
  // sibling resolves by bare name the same way a module-level global
  // would in real Jinja.
  Dict.SetTemplate('mod.txt',
    '{% macro _h() %}H{% endmacro %}{% macro pub() %}[{{ _h() }}]{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "mod.txt" as mod %}{{ mod.pub() }}');
  AssertEquals('[H]', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestPublicMacroStillCallsPrivateSiblingViaFromImport;
begin
  Dict.SetTemplate('mod.txt',
    '{% macro _h() %}H{% endmacro %}{% macro pub() %}[{{ _h() }}]{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% from "mod.txt" import pub %}{{ pub() }}');
  AssertEquals('[H]', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestFromImportSecondSegmentUnderscoreNameRaises;
begin
  // pins that the check runs for every segment in the comma-separated
  // list, not only the first.
  Dict.SetTemplate('mod.txt', '{% macro a() %}A{% endmacro %}{% macro _b() %}B{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% from "mod.txt" import a, _b %}{{ a() }}');
  try
    Env.RenderTemplate('main.txt', Ctx);
    Fail('expected the parse to reject the second import segment''s underscore name');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected -- parse happens before this template is even rendered
  end;
end;

procedure TTestGingerRender.TestImportedMacroSeesModuleLevelSetVariable;
begin
  // ADR-0036: the seeded namespace covers {% set %} top-level bindings
  // too, not just sibling macros -- matches real Jinja's module-global
  // lookup, which doesn't distinguish how a name was bound.
  Dict.SetTemplate('mod.txt',
    '{% set cfg = "X" %}{% macro pub() %}[{{ cfg }}]{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "mod.txt" as mod %}{{ mod.pub() }}');
  AssertEquals('[X]', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestImportedMacroParamShadowsModuleLevelSibling;
begin
  // the macro's own parameter must still win over a same-named module
  // sibling -- the namespace seed happens before param binding, so an
  // ordinary SetVar overwrite in the same frame takes precedence.
  Dict.SetTemplate('mod.txt',
    '{% macro h() %}SIBLING{% endmacro %}{% macro pub(h) %}[{{ h }}]{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "mod.txt" as mod %}{{ mod.pub("PARAM") }}');
  AssertEquals('[PARAM]', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestNestedImportKeepsInnerModulesOwnSiblingLookupViaImport;
begin
  // advisor caught this before commit: module A itself imports module
  // B, so B's macros get OwnObject'd into ModuleCtx_A's frame 0 just
  // like A's own, and A's own ImportModuleNamespace call re-discovers
  // them in its own TakeOwnedObjects(0) -- the field must be set only
  // the FIRST time (B's own import, which finishes first), or B's
  // "bx" would get stamped with A's namespace instead of B's own,
  // losing B's private "_by" sibling the moment anything re-exports
  // it. Ground-truthed against real Jinja: '<[BY]>'.
  Dict.SetTemplate('b.txt',
    '{% macro _by() %}BY{% endmacro %}{% macro bx() %}[{{ _by() }}]{% endmacro %}');
  Dict.SetTemplate('a.txt',
    '{% import "b.txt" as b %}{% macro ax() %}<{{ b.bx() }}>{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "a.txt" as a %}{{ a.ax() }}');
  AssertEquals('<[BY]>', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestNestedImportKeepsInnerModulesOwnSiblingLookupViaFromImport;
begin
  Dict.SetTemplate('b.txt',
    '{% macro _by() %}BY{% endmacro %}{% macro bx() %}[{{ _by() }}]{% endmacro %}');
  Dict.SetTemplate('a.txt',
    '{% from "b.txt" import bx %}{% macro ax() %}<{{ bx() }}>{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "a.txt" as a %}{{ a.ax() }}');
  AssertEquals('<[BY]>', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestCallBlockBasic;
begin
  AssertEquals('<div>Hi</div>', RenderOf(
    '{% macro wrapper() %}<div>{{ caller() }}</div>{% endmacro %}' +
    '{% call wrapper() %}Hi{% endcall %}'));
end;

procedure TTestGingerRender.TestCallBlockWithParamPassedToBody;
begin
  AssertEquals('[1][2][3]', RenderOf(
    '{% macro dump(items) %}{% for i in items %}{{ caller(i) }}{% endfor %}{% endmacro %}' +
    '{% call(x) dump([1, 2, 3]) %}[{{ x }}]{% endcall %}'));
end;

procedure TTestGingerRender.TestCallerSeesCallSiteScopeNotMacroParams;
begin
  // caller()'s own scope is the call site's, not the invoking macro's --
  // the macro parameter "user" must not shadow the call site's "user"
  // inside the block passed to {% call %} (ADR-0010, point 3).
  Ctx.SetVar('user', GingerStr('call-site-user'));
  AssertEquals('[call-site-user]', RenderOf(
    '{% macro wrap(user) %}[{{ caller() }}]{% endmacro %}' +
    '{% call wrap("macro-user") %}{{ user }}{% endcall %}'));
end;

procedure TTestGingerRender.TestMacroVarargsCatchesExtraPositional;
begin
  AssertEquals('1:[2, 3]', RenderOf(
    '{% macro f(a) %}{{ a }}:{{ varargs }}{% endmacro %}{{ f(1, 2, 3) }}'));
  // No overflow: varargs is still a list (empty), never undefined.
  AssertEquals('1:[]', RenderOf(
    '{% macro f(a) %}{{ a }}:{{ varargs }}{% endmacro %}{{ f(1) }}'));
end;

procedure TTestGingerRender.TestMacroKwargsCatchesExtraKeyword;
begin
  AssertEquals('1:{''b'': 2}', RenderOf(
    '{% macro f(a) %}{{ a }}:{{ kwargs }}{% endmacro %}{{ f(1, b=2) }}'));
end;

procedure TTestGingerRender.TestMacroWithoutVarargsStillRaisesOnExtraPositional;
begin
  // A macro that never references "varargs" still rejects extra
  // positional args outright -- the catch-all is opt-in per macro.
  try
    RenderOf('{% macro f(a) %}{{ a }}{% endmacro %}{{ f(1, 2) }}');
    Fail('expected an error for too many positional macro arguments');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestMacroWithoutKwargsStillRaisesOnUnknownKeyword;
begin
  try
    RenderOf('{% macro f(a) %}{{ a }}{% endmacro %}{{ f(a=1, zzz=2) }}');
    Fail('expected an error for an unknown macro keyword argument');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestCallBlockThroughImport;
begin
  // forms.txt's top level owns both a macro and a caller() callable
  // (from its own {% call %} block) -- guards ImportModuleNamespace's
  // ownership-transfer loop against a non-TGingerMacroCallable owned
  // object (ADR-0010).
  Dict.SetTemplate('forms.txt',
    '{% macro wrapper() %}<{{ caller() }}>{% endmacro %}' +
    '{% call wrapper() %}X{% endcall %}');
  Dict.SetTemplate('main.txt', '[{% import "forms.txt" as forms %}]');
  AssertEquals('[]', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestIncludeCycleRaisesCleanly;
begin
  Dict.SetTemplate('a.txt', '{% include "b.txt" %}');
  Dict.SetTemplate('b.txt', '{% include "a.txt" %}');
  try
    Env.RenderTemplate('a.txt', Ctx);
    Fail('expected a clean error for an include cycle, not a stack overflow');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestExtendsCycleRaisesCleanly;
begin
  Dict.SetTemplate('a.txt', '{% extends "b.txt" %}');
  Dict.SetTemplate('b.txt', '{% extends "a.txt" %}');
  try
    Env.RenderTemplate('a.txt', Ctx);
    Fail('expected a clean error for an extends cycle, not a stack overflow');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestImportCycleRaisesCleanly;
begin
  Dict.SetTemplate('a.txt', '{% import "b.txt" as b %}');
  Dict.SetTemplate('b.txt', '{% import "a.txt" as a %}');
  try
    Env.RenderTemplate('a.txt', Ctx);
    Fail('expected a clean error for an import cycle, not a stack overflow');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestRepeatedIncludeInLoopIsNotMistakenForACycle;
begin
  // A stack tied to call nesting, not a "seen before" set: the same
  // template included three times in a row (never nested inside
  // itself) must not come anywhere near the depth guard.
  Dict.SetTemplate('greeting.txt', 'Hi ');
  Dict.SetTemplate('main.txt', '{% for i in [1, 2, 3] %}{% include "greeting.txt" %}{% endfor %}');
  AssertEquals('Hi Hi Hi ', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestNestedBlockOverriddenThroughThreeLevelExtendsChain;
begin
  // root.txt defines "outer" with "inner" nested inside it; mid.txt
  // extends root.txt and overrides "outer" (itself with a nested
  // "inner"); child.txt extends mid.txt and overrides only the nested
  // "inner" -- which must reach all the way through mid's own "outer"
  // override, not get lost because mid is a non-final link in the
  // chain (ADR-0012).
  Dict.SetTemplate('root.txt',
    '{% block outer %}[root-outer-start{% block inner %}root-inner{% endblock %}root-outer-end]{% endblock %}');
  Dict.SetTemplate('mid.txt',
    '{% extends "root.txt" %}{% block outer %}[mid-outer-start{% block inner %}mid-inner{% endblock %}mid-outer-end]{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "mid.txt" %}{% block inner %}CHILD{% endblock %}');
  AssertEquals('[mid-outer-startCHILDmid-outer-end]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestScopedBlockRendersSameAsPlainBlock;
begin
  AssertEquals('...', RenderOf('{% block body scoped %}...{% endblock %}'));
end;

procedure TTestGingerRender.TestCallerParamDefaultTakesEffect;
begin
  AssertEquals('42', RenderOf(
    '{% macro wrap() %}{{ caller() }}{% endmacro %}' +
    '{% call(x=42) wrap() %}{{ x }}{% endcall %}'));
end;

procedure TTestGingerRender.TestCallerMissingRequiredParamRaises;
begin
  try
    RenderOf(
      '{% macro wrap() %}{{ caller() }}{% endmacro %}' +
      '{% call(x) wrap() %}{{ x }}{% endcall %}');
    Fail('expected an error for a caller() call missing a required parameter');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestNestedCallBlocksCompose;
begin
  // A {% call %} block whose own body contains another {% call %}
  // block -- each builds its own TGingerCallerCallable independently,
  // so they should compose without interfering (ADR-0013).
  AssertEquals('[<X>]', RenderOf(
    '{% macro inner() %}<{{ caller() }}>{% endmacro %}' +
    '{% macro outer() %}[{{ caller() }}]{% endmacro %}' +
    '{% call outer() %}{% call inner() %}X{% endcall %}{% endcall %}'));
end;

procedure TTestGingerRender.TestBlockNestedInsideSetBlockFormOverriddenThroughExtends;
begin
  // "inner" sits inside mid.txt's {% set %}...{% endset %} body, not
  // at mid.txt's own top level -- CollectBlocks must still find it
  // there (ADR-0013) for child.txt's override to reach all the way
  // through to root.txt's rendered output.
  Dict.SetTemplate('root.txt',
    '{% set wrapper %}[root-wrap-start{% block inner %}root-inner{% endblock %}root-wrap-end]{% endset %}{{ wrapper }}');
  Dict.SetTemplate('mid.txt',
    '{% extends "root.txt" %}{% set wrapper %}[mid-wrap-start{% block inner %}mid-inner|{{ super() }}{% endblock %}mid-wrap-end]{% endset %}');
  // super() at *both* levels exercises the actual regressions this
  // test's ExtractPreamble/ResolveExtendsChain ordering bugs risked:
  // (1) taking the whole {% set %} node into the preamble before
  // CollectBlocks ran would drop "inner" out of the override chain
  // entirely; (2) rendering a preamble before RegisterOwnBlocks
  // finished would leave this chain missing its root.txt fallback
  // link, so mid's super() here would raise "no parent block" instead
  // of reaching root-inner (ADR-0018's amendment).
  Dict.SetTemplate('child.txt',
    '{% extends "mid.txt" %}{% block inner %}CHILD|{{ super() }}{% endblock %}');
  AssertEquals('[root-wrap-startCHILD|mid-inner|root-innerroot-wrap-end]',
    Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSuperChainReachesBaseTemplateThroughNestedBlock;
begin
  // "inner" is nested inside "outer" at every level. child overrides
  // "inner" and calls super(); mid's own copy of "inner" (nested inside
  // its "outer" override) also calls super() -- that second super()
  // must still reach root's "inner" default, even though root's copy
  // only becomes live by walking "outer"'s own chain, a name "inner"'s
  // chain never otherwise touches (ADR-0014 bugfix).
  Dict.SetTemplate('root.txt',
    '{% block outer %}[R{% block inner %}root-inner{% endblock %}]{% endblock %}');
  Dict.SetTemplate('mid.txt',
    '{% extends "root.txt" %}' +
    '{% block outer %}[M{% block inner %}mid-inner|{{ super() }}{% endblock %}]{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "mid.txt" %}{% block inner %}CHILD|{{ super() }}{% endblock %}');
  AssertEquals('[MCHILD|mid-inner|root-inner]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestCallerDoesNotLeakIntoPlainlyCalledMacro;
begin
  // b() is called plainly (no {% call %}) from inside a(), which was
  // itself invoked via {% call %} -- b() must not see a's caller just
  // because dynamic scoping still has a's frame on the stack below it.
  AssertEquals('XFalse', RenderOf(
    '{% macro b() %}{{ caller is defined }}{% endmacro %}' +
    '{% macro a() %}{{ caller() }}{{ b() }}{% endmacro %}' +
    '{% call a() %}X{% endcall %}'));
end;

procedure TTestGingerRender.TestCallerAcceptsKeywordArguments;
begin
  AssertEquals('1-2', RenderOf(
    '{% macro wrap() %}{{ caller(y=2) }}{% endmacro %}' +
    '{% call(x=1, y=0) wrap() %}{{ x }}-{{ y }}{% endcall %}'));
end;

procedure TTestGingerRender.TestMacroRecursionBeyondDepthCapRaisesCleanly;
begin
  try
    RenderOf(
      '{% macro f(n) %}{% if n > 0 %}{{ f(n - 1) }}{% endif %}{% endmacro %}{{ f(200) }}');
    Fail('expected a clean error for macro recursion past the depth cap, not a stack overflow');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      ; // expected
  end;
end;

procedure TTestGingerRender.TestMacroRecursionWellUnderDepthCapSucceeds;
begin
  AssertEquals('10987654321', RenderOf(
    '{% macro f(n) %}{% if n > 0 %}{{ n }}{{ f(n - 1) }}{% endif %}{% endmacro %}{{ f(10) }}'));
end;

procedure TTestGingerRender.TestMacroRecursionNearDepthCapThroughForWithFilterSucceeds;
var
  Expected: string;
  N: Integer;
begin
  // TestMacroRecursionWellUnderDepthCapSucceeds only proves ~10 levels
  // fit on the light if/output/call path. A real FPC stack overflow
  // from deep recursion crashes the process -- it does not raise an
  // exception -- so the depth cap (ADR-0011/0014) actually needs to
  // fire *before* the native stack runs out even when each recursive
  // level is heavier: going through a "for", a "with", and a filter
  // call, not just a bare macro call. 99 levels (MaxLoadDepth - 1)
  // succeeding here is the real regression guard; the companion
  // "beyond the cap" test already confirms 200 levels raises cleanly
  // rather than crashing.
  Expected := '';
  for N := 99 downto 1 do
    Expected := Expected + IntToStr(N);
  AssertEquals(Expected, RenderOf(
    '{% macro f(n) %}{% if n > 0 %}' +
    '{% for i in [1] %}{% with x = n %}{{ x }}{{ f(n - 1)|upper }}{% endwith %}{% endfor %}' +
    '{% endif %}{% endmacro %}{{ f(99) }}'));
end;

procedure TTestGingerRender.TestUpstreamThreeLevelSuperChain;
begin
  // test_inheritance.py::TestInheritance.test_super
  Dict.SetTemplate('a.txt',
    '{% block intro %}INTRO{% endblock %}|BEFORE|{% block data %}INNER{% endblock %}|AFTER');
  Dict.SetTemplate('b.txt', '{% extends "a.txt" %}{% block data %}({{ super() }}){% endblock %}');
  Dict.SetTemplate('c.txt',
    '{% extends "b.txt" %}{% block intro %}--{{ super() }}--{% endblock %}' +
    '{% block data %}[{{ super() }}]{% endblock %}');
  AssertEquals('--INTRO--|BEFORE|[(INNER)]|AFTER', Env.RenderTemplate('c.txt', Ctx));
end;

procedure TTestGingerRender.TestUpstreamCallerUndefinedWithoutCallBlock;
begin
  // test_core_tags.py::TestMacros.test_caller_undefined
  AssertEquals('False', RenderOf(
    '{% macro foo() %}{{ caller is defined }}{% endmacro %}{{ foo() }}'));
end;

procedure TTestGingerRender.TestUpstreamCallBlockInsideFor;
begin
  // test_core_tags.py::TestForLoop.test_call_in_loop
  AssertEquals('[1][2][3]', RenderOf(
    '{% macro dump(x) %}[{{ caller() }}]{% endmacro %}' +
    '{% for item in [1, 2, 3] %}{% call dump(item) %}{{ item }}{% endcall %}{% endfor %}'));
end;

procedure TTestGingerRender.TestWhitespaceControlInForLoopProducesNoStrayNewlines;
begin
  // Written the way a real, readable template would be -- the tag's
  // own line's indentation and newline must not leak into the output
  // on every iteration, even though the lexer only ever sees this
  // source once (ADR-0015).
  Ctx.SetVar('seq', GingerList([GingerInt(1), GingerInt(2), GingerInt(3)]));
  AssertEquals('123', RenderOf(
    '{% for i in seq -%}' + #10 +
    '  {{ i }}' + #10 +
    '{%- endfor %}'));
end;

procedure TTestGingerRender.TestRaisingPathsLeaveCtxCleanForReuse;
var
  StartFrameDepth, StartLoadDepth: Integer;

  procedure AssertCtxClean(const Msg: string);
  begin
    AssertEquals(Msg + ': frame depth', StartFrameDepth, Ctx.FrameDepth);
    AssertEquals(Msg + ': load depth', StartLoadDepth, Ctx.LoadDepth);
  end;

begin
  // RenderOf (and TGingerEnvironment.RenderTemplate) now push/pop their
  // own render-scoped frame around every call, so a top-level binding
  // from one render never outlives it on a reused Ctx (ADR-0016
  // amendment) -- FrameDepth/LoadDepth are expected back at exactly
  // their pre-test values after every case below, no warmup needed.
  StartFrameDepth := Ctx.FrameDepth;
  StartLoadDepth := Ctx.LoadDepth;

  Dict.SetTemplate('a.txt', '{% include "b.txt" %}');
  Dict.SetTemplate('b.txt', '{% include "a.txt" %}');
  try
    Env.RenderTemplate('a.txt', Ctx);
    Fail('expected an include cycle error');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do ; // expected
  end;
  AssertCtxClean('after include cycle');

  try
    RenderOf(
      '{% macro f(n) %}{% if n > 0 %}{{ f(n - 1) }}{% endif %}{% endmacro %}{{ f(200) }}');
    Fail('expected a macro recursion depth error');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do ; // expected
  end;
  AssertCtxClean('after macro recursion past depth cap');

  try
    RenderOf('{% for i in [1] %}{{ nope() }}{% endfor %}');
    Fail('expected an error for calling an undefined name');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do ; // expected
  end;
  AssertCtxClean('after a raise inside a for body');

  try
    RenderOf(
      '{% macro f() %}{{ caller() }}{% endmacro %}' +
      '{% call f() %}{{ nope() }}{% endcall %}');
    Fail('expected an error for calling an undefined name inside caller()');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do ; // expected
  end;
  AssertCtxClean('after a raise inside a caller() body');

  // ADR-0019: a tuple-unpacking arity mismatch raises from inside the
  // "for" case's own nested try/finally (outer per-loop frame, inner
  // per-iteration frame) -- exactly the two-level frame structure
  // ADR-0016 is about; a leak here would be new, not a stranded frame
  // some earlier ADR already guarded against.
  try
    RenderOf('{% for a, b in [[1]] %}{% endfor %}');
    Fail('expected an arity-mismatch error for tuple unpacking');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do ; // expected
  end;
  AssertCtxClean('after an unpack arity-mismatch raise inside a for body');

  // Confirms the underlying leak this guards against, not just the
  // bookkeeping: the stranded "for" frame from the third case, if it
  // had not been popped, would make "i" still resolve to 1 here.
  AssertEquals('', RenderOf('{{ i }}'));
end;

procedure TTestGingerRender.TestTopLevelBindingsDoNotSurviveBetweenSeparateRenders;
begin
  // A long-lived "globals" Ctx shared across requests must not let one
  // render's top-level {% set %}/{% macro %} bleed into the next.
  // RenderOf('{{ leaked }}') below would also be a use-after-free, not
  // just a wrong answer, if the first render's frame had not been
  // popped -- "m" would still point at a macro body belonging to Nodes
  // that call's RenderOf already freed.
  RenderOf('{% set leaked = 1 %}{% macro m() %}{% endmacro %}');
  AssertEquals('', RenderOf('{{ leaked }}'));
end;

procedure TTestGingerRender.TestChildsOwnMacroCallableFromBaseTemplateBody;
begin
  // Not a verbatim upstream port (no current test_regression.py case
  // matches this exact shape -- the two below are the real ports) --
  // this is a Ginger-specific regression check for the general claim
  // ADR-0018 makes: a child's own top-level macro must exist and be
  // callable at all once the base template renders, including from a
  // macro the base itself defines and calls in its own top-level
  // content (not from inside a block override). Before ADR-0018,
  // ParseExtends discarded every non-block node, so "p" never existed.
  Dict.SetTemplate('a.txt', '{% macro i() %}{{ p(''a'', b) }}{% endmacro %}' + '[{% for b in [1, 2] %}{{ i() }}{% endfor %}]');
  Dict.SetTemplate('b.txt', '{% extends "a.txt" %}{% macro p(a, b) %}{{ a }}{{ b }}{% endmacro %}');
  AssertEquals('[a1a2]', Env.RenderTemplate('b.txt', Ctx));
end;

procedure TTestGingerRender.TestUpstreamBlockFormSetSurvivesExtends;
begin
  // test_regression.py::test_block_set_with_extends. The block form of
  // {% set %} (not just the inline form) must also survive extends --
  // this is the exact case ExtractPreamble's first implementation got
  // wrong (see ADR-0018's amendment): it must run after CollectBlocks
  // has already moved any block nested inside a set body out to the
  // override chain, not before.
  Dict.SetTemplate('main.txt', '{% block body %}[{{ x }}]{% endblock %}');
  Dict.SetTemplate('child.txt', '{% extends "main.txt" %}{% set x %}42{% endset %}');
  AssertEquals('[42]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestUpstreamSetAfterExtendsVisibleToAnIncludedTemplate;
begin
  // test_regression.py::test_scopes_and_include.
  Dict.SetTemplate('include.txt', '{{ var }}');
  Dict.SetTemplate('base.txt', '{% include "include.txt" %}');
  Dict.SetTemplate('child.txt', '{% extends "base.txt" %}{% set var = 42 %}');
  AssertEquals('42', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestUpstreamFixedMacroScopingBug;
var
  Words: TTestStringArray;
begin
  // test_inheritance.py::TestBugFix.test_fixed_macro_scoping_bug.
  // The one upstream case covering a three-level extends chain, the
  // same macro name defined independently at two of those levels,
  // doubly-nested blocks, and indented {% extends %} tags all at
  // once -- exactly the shape ADR-0018's ordering bugs needed to go
  // wrong in (preamble-before-RegisterOwnBlocks, and child-first
  // instead of nearest-wins ordering). Output compared word-by-word
  // (SplitOnWhitespace), matching the upstream assertion's own
  // ".split() == [...]" rather than Ginger's exact whitespace, since
  // Ginger has no trim_blocks/lstrip_blocks equivalent to the test's
  // own template indentation.
  Dict.SetTemplate('test.html',
    #10 + '        {% extends ''details.html'' %}' + #10 + #10 +
    '        {% macro my_macro() %}' + #10 +
    '        my_macro' + #10 +
    '        {% endmacro %}' + #10 + #10 +
    '        {% block inner_box %}' + #10 +
    '            {{ my_macro() }}' + #10 +
    '        {% endblock %}' + #10 + '            ');
  Dict.SetTemplate('details.html',
    #10 + '        {% extends ''standard.html'' %}' + #10 + #10 +
    '        {% macro my_macro() %}' + #10 +
    '        my_macro' + #10 +
    '        {% endmacro %}' + #10 + #10 +
    '        {% block content %}' + #10 +
    '            {% block outer_box %}' + #10 +
    '                outer_box' + #10 +
    '                {% block inner_box %}' + #10 +
    '                    inner_box' + #10 +
    '                {% endblock %}' + #10 +
    '            {% endblock %}' + #10 +
    '        {% endblock %}' + #10 + '        ');
  Dict.SetTemplate('standard.html',
    #10 + '        {% block content %}&nbsp;{% endblock %}' + #10 + '        ');
  Words := SplitOnWhitespace(Env.RenderTemplate('test.html', Ctx));
  AssertEquals(2, Length(Words));
  AssertEquals('outer_box', Words[0]);
  AssertEquals('my_macro', Words[1]);
end;

procedure TTestGingerRender.TestFromImportAfterExtendsUsableInsideBlock;
begin
  // The standard layout pattern: extend a base template, import a
  // helper macro at the child's top level, then call it from inside a
  // block override -- real Jinja supports this; before ADR-0018 the
  // {% from import %} node was silently discarded.
  Dict.SetTemplate('forms.txt', '{% macro field(name) %}<input name="{{ name }}">{% endmacro %}');
  Dict.SetTemplate('base.txt', '[{% block body %}{% endblock %}]');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}' +
    '{% from "forms.txt" import field %}' +
    '{% block body %}{{ field("user") }}{% endblock %}');
  AssertEquals('[<input name="user">]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestSetAfterExtendsVisibleToBaseTemplate;
begin
  // The "Highlighting Active Menu Items" trick from Jinja's own docs:
  // {% extends "layout.html" %}{% set active_page = "index" %}, where
  // the layout reads active_page while rendering its own body (not
  // from inside a block override -- the base template's top-level
  // content itself).
  Dict.SetTemplate('layout.txt', '[{{ active_page }}|{% block body %}{% endblock %}]');
  Dict.SetTemplate('child.txt',
    '{% extends "layout.txt" %}{% set active_page = "index" %}' +
    '{% block body %}Body{% endblock %}');
  AssertEquals('[index|Body]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestNearestLevelsPreambleBindingWinsOverAnAncestors;
begin
  // Every level's preamble writes into the same Ctx frame, so running
  // them in the wrong order would let the *farthest* ancestor's
  // same-named binding win instead of the nearest template's --
  // exactly backwards from how a block override already picks
  // nearest-wins. mid.txt and child.txt each define their own "btn"
  // macro; child's block must see its own.
  Dict.SetTemplate('root.txt', '[{% block body %}{% endblock %}]');
  Dict.SetTemplate('mid.txt',
    '{% extends "root.txt" %}{% macro btn() %}MID{% endmacro %}');
  Dict.SetTemplate('child.txt',
    '{% extends "mid.txt" %}{% macro btn() %}CHILD{% endmacro %}' +
    '{% block body %}{{ btn() }}{% endblock %}');
  AssertEquals('[CHILD]', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestUpstreamForContextVars;
var
  Items: TGingerValueArray;
begin
  // test_context_vars, simplified to a single plain Ginger list (no
  // Python iterator/generator equivalent to loop over). "###" (as
  // upstream itself uses) separates the two records unambiguously --
  // no whitespace-trim subtleties to get right.
  SetLength(Items, 2);
  Items[0] := GingerInt(42);
  Items[1] := GingerInt(24);
  Ctx.SetVar('seq', GingerList(Items));
  AssertEquals('1|0|2|1|True|False|2###2|1|1|0|False|True|2###', RenderOf(
    '{% for item in seq %}{{ loop.index }}|{{ loop.index0 }}|{{ loop.revindex }}|' +
    '{{ loop.revindex0 }}|{{ loop.first }}|{{ loop.last }}|{{ loop.length }}###{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamForCycling;
var
  Items: TGingerValueArray;
  I: Integer;
begin
  SetLength(Items, 4);
  for I := 0 to 3 do Items[I] := GingerInt(I);
  Ctx.SetVar('seq', GingerList(Items));
  // Upstream's own test runs this same loop twice (once with literal
  // args, once with loop.cycle(*through)) and concatenates both halves
  // -- Ginger has no *args-splat syntax, so this keeps just the first
  // half: one loop.cycle() call per iteration across 4 items.
  AssertEquals('<1><2><1><2>', RenderOf(
    '{% for item in seq %}{{ loop.cycle(''<1>'', ''<2>'') }}{% endfor %}'));
  // Keyed off loop.index0, not a count of calls: two calls in the same
  // iteration must give the same value (real Jinja's own
  // LoopContext.cycle picks "args[index0 % len(args)]").
  AssertEquals('<1><1><2><2><1><1><2><2>', RenderOf(
    '{% for item in seq %}{{ loop.cycle(''<1>'', ''<2>'') }}{{ loop.cycle(''<1>'', ''<2>'') }}{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamForLookaround;
var
  Items: TGingerValueArray;
  I: Integer;
begin
  SetLength(Items, 4);
  for I := 0 to 3 do Items[I] := GingerInt(I);
  Ctx.SetVar('seq', GingerList(Items));
  AssertEquals('x-0-1|0-1-2|1-2-3|2-3-x|', RenderOf(
    '{% for item in seq -%}' +
    '{{ loop.previtem|default(''x'') }}-{{ item }}-{{ loop.nextitem|default(''x'') }}|' +
    '{%- endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamForScopedSpecialVar;
begin
  // A nested "for" must get its own "loop" -- the outer loop's
  // loop.first must not be shadowed by, or leak into, the inner one's.
  Ctx.SetVar('seq', GingerList([GingerStr('ab'), GingerStr('cd')]));
  AssertEquals('[True|True|False][False|True|False]', RenderOf(
    '{% for s in seq %}[{{ loop.first }}{% for c in s %}' +
    '|{{ loop.first }}{% endfor %}]{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamForLoopElseHasNoLoopVar;
begin
  // {% for %}...{% else %}{{ loop }}{% endfor %}: the else branch never
  // enters the "with items" path, so "loop" is simply undefined there
  // -- renders as empty, same as upstream.
  AssertEquals('', RenderOf('{% for item in [] %}...{% else %}{{ loop }}{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamForUnpacking;
begin
  AssertEquals('1|2|3', RenderOf(
    '{% for a, b, c in [[1, 2, 3]] %}{{ a }}|{{ b }}|{{ c }}{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamForIntendedScopingWithSet;
begin
  // A {% set %} inside a "for" body must not leak into the next
  // iteration -- each iteration needs its own frame, nested inside the
  // per-loop frame "loop.cycle()" lives in.
  Ctx.SetVar('x', GingerInt(0));
  Ctx.SetVar('seq', GingerList([GingerInt(1), GingerInt(2), GingerInt(3)]));
  AssertEquals('010203', RenderOf(
    '{% for item in seq %}{{ x }}{% set x = item %}{{ x }}{% endfor %}'));

  Ctx.SetVar('x', GingerInt(0));
  AssertEquals('919293', RenderOf(
    '{% set x = 9 %}{% for item in seq %}{{ x }}{% set x = item %}{{ x }}{% endfor %}'));
end;

procedure TTestGingerRender.TestUpstreamForLoopVarNamedLoopIsUnassignable;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    RenderOf('{% for loop in seq %}...{% endfor %}');
  except
    on E: EGingerTemplateParseError do Raised := True;
  end;
  if not Raised then
    Fail('expected a parse error for "for loop in ..."');
end;

procedure TTestGingerRender.TestUpstreamForLoopChanged;
var
  Items: TGingerValueArray;
begin
  SetLength(Items, 9);
  Items[0] := GingerNone; Items[1] := GingerNone;
  Items[2] := GingerInt(1); Items[3] := GingerInt(2); Items[4] := GingerInt(2);
  Items[5] := GingerInt(3); Items[6] := GingerInt(4); Items[7] := GingerInt(4);
  Items[8] := GingerInt(4);
  Ctx.SetVar('seq', GingerList(Items));
  // Verbatim upstream source (whitespace included), relying on
  // ADR-0015's manual whitespace control to strip exactly what
  // upstream's own -%}/{%- do, so this doubles as a whitespace-control
  // regression check, not just a loop.changed() one.
  AssertEquals('True,False,True,True,False,True,True,False,False,', RenderOf(
    '{% for item in seq -%}' + #10 +
    '            {{ loop.changed(item) }},' + #10 +
    '        {%- endfor %}'));
end;

procedure TTestGingerRender.TestLoopChangedDiscriminatesFromAlwaysTruthyTextReturn;
begin
  // If the gvCallable eval branch ever goes back to wrapping every
  // callable's result in GingerStr(...), "False" is a non-empty string
  // and therefore truthy -- {% if loop.changed(x) %} would then be
  // "True" on every iteration, giving CCC instead of CSC.
  Ctx.SetVar('seq', GingerList([GingerInt(1), GingerInt(1), GingerInt(2)]));
  AssertEquals('CSC', RenderOf(
    '{% for x in seq %}{% if loop.changed(x) %}C{% else %}S{% endif %}{% endfor %}'));
end;

procedure TTestGingerRender.TestLoopCycleReturnsOriginalValueNotText;
begin
  // loop.cycle(10, 20) must hand back the actual int 10/20, not the
  // rendered text "10"/"20" -- only provable by doing further
  // arithmetic on the result, which a string couldn't support.
  Ctx.SetVar('seq', GingerList([GingerInt(0), GingerInt(1)]));
  AssertEquals('1121', RenderOf('{% for i in seq %}{{ loop.cycle(10, 20) + 1 }}{% endfor %}'));
end;

procedure TTestGingerRender.TestMacroCalledFromForBodyDoesNotSeeAmbientLoop;
begin
  AssertEquals('[][]', RenderOf(
    '{% macro m() %}[{{ loop.index }}]{% endmacro %}' +
    '{% for x in [1, 2] %}{{ m() }}{% endfor %}'));
end;

procedure TTestGingerRender.TestCallerBodyFromInsideForBodyStillSeesLoop;
begin
  // A caller()-body's own frame chain goes back to the {% call %}'s
  // call site, not a macro's -- HideFramesAbove only hides frames
  // *above* that call site, so the "for" iteration frame the call sits
  // inside of (and "loop" bound in it) stays visible.
  AssertEquals('12', RenderOf(
    '{% macro m() %}{{ caller() }}{% endmacro %}' +
    '{% for x in [1, 2] %}{% call m() %}{{ loop.index }}{% endcall %}{% endfor %}'));
end;

procedure TTestGingerRender.TestDictItemsKeysValuesGet;
var
  D: TGingerValue;
begin
  D := GingerEmptyDict;
  D := GingerDictSet(D, 'a', GingerInt(1));
  D := GingerDictSet(D, 'b', GingerInt(2));
  Ctx.SetVar('d', D);
  AssertEquals('a=1,b=2', RenderOf(
    '{% for k, v in d.items() %}{{ k }}={{ v }}{% if not loop.last %},{% endif %}{% endfor %}'));
  AssertEquals('a,b', RenderOf(
    '{% for k in d.keys() %}{{ k }}{% if not loop.last %},{% endif %}{% endfor %}'));
  AssertEquals('1,2', RenderOf(
    '{% for v in d.values() %}{{ v }}{% if not loop.last %},{% endif %}{% endfor %}'));
  AssertEquals('1', RenderOf('{{ d.get(''a'') }}'));
  AssertEquals('missing', RenderOf('{{ d.get(''z'', ''missing'') }}'));
end;

procedure TTestGingerRender.TestFirstLastOnDictReturnFirstLastKey;
var
  D: TGingerValue;
begin
  // Ground-truthed against real Jinja: {{ d|first }} / {{ d|last }}
  // with d={'a':1,'b':2,'c':3} renders "a / c" -- both filters iterate
  // a dict by its keys (insertion order), same as {% for k in d %}.
  D := GingerEmptyDict;
  D := GingerDictSet(D, 'a', GingerInt(1));
  D := GingerDictSet(D, 'b', GingerInt(2));
  D := GingerDictSet(D, 'c', GingerInt(3));
  Ctx.SetVar('d', D);
  AssertEquals('a', RenderOf('{{ d|first }}'));
  AssertEquals('c', RenderOf('{{ d|last }}'));
end;

procedure TTestGingerRender.TestFirstLastOnEmptyDictReturnUndefined;
begin
  // Ground-truthed: real Jinja renders both as empty, same as an empty
  // list/string already does (environment.undefined(...), the default
  // Undefined's display text).
  Ctx.SetVar('d', GingerEmptyDict);
  AssertEquals('', RenderOf('{{ d|first }}'));
  AssertEquals('', RenderOf('{{ d|last }}'));
end;

procedure TTestGingerRender.TestImportedMacroNamedItemsWinsOverDictItemsMethod;
begin
  // The key-first deviation from real Jinja (ADR-0019): a dict's own
  // "items" key, if it has one, wins over the builtin .items() method
  // -- a module namespace's own macro must be reachable the same way.
  Dict.SetTemplate('mod.txt', '{% macro items() %}custom-items{% endmacro %}');
  Dict.SetTemplate('main.txt', '{% import "mod.txt" as ns %}{{ ns.items() }}');
  AssertEquals('custom-items', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestAutoescapeEscapesPlainOutput;
begin
  AssertEquals('<b>', RenderOf('{{ "<b>" }}'));
  Ctx.Autoescape := True;
  AssertEquals('&lt;b&gt;', RenderOf('{{ "<b>" }}'));
end;

procedure TTestGingerRender.TestAutoescapeEscapeFilterIsIdempotent;
begin
  Ctx.Autoescape := True;
  AssertEquals('&lt;b&gt;', RenderOf('{{ "<b>"|e|e }}'));
end;

procedure TTestGingerRender.TestAutoescapeMacroOutputIsNotDoubleEscaped;
begin
  // The case that motivated ADR-0020: a macro's own rendered body is
  // template-authored markup, not a raw value -- it must come back
  // Safe, or this would render "&lt;b&gt;" instead.
  Ctx.Autoescape := True;
  AssertEquals('<b>', RenderOf('{% macro m() %}<b>{% endmacro %}{{ m() }}'));
end;

procedure TTestGingerRender.TestAutoescapeMacroArgumentEscapesExactlyOnce;
begin
  Ctx.Autoescape := True;
  AssertEquals('&lt;i&gt;', RenderOf(
    '{% macro m(x) %}{{ x }}{% endmacro %}{{ m("<i>") }}'));
end;

procedure TTestGingerRender.TestAutoescapeCallerAndSuperOutputAreSafe;
begin
  Ctx.Autoescape := True;
  // caller() mixing literal markup with an escaped sub-expression.
  AssertEquals('<b>&lt;i&gt;</b>', RenderOf(
    '{% macro wrap() %}<b>{{ caller() }}</b>{% endmacro %}' +
    '{% call wrap() %}{{ "<i>" }}{% endcall %}'));
  // super() -- the base's own literal markup plus the override's.
  Dict.SetTemplate('base.txt', '{% block body %}<base>{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block body %}<child>{{ super() }}{% endblock %}');
  AssertEquals('<child><base>', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestAutoescapeBlockFormSetIsSafe;
begin
  Ctx.Autoescape := True;
  AssertEquals('<b>', RenderOf('{% set x %}<b>{% endset %}{{ x }}'));
end;

procedure TTestGingerRender.TestAutoescapeConcatenationEscapesTheUnsafeSide;
begin
  Ctx.Autoescape := True;
  // A Safe operand is trusted as-is; the other side still gets escaped
  // -- matching Python markupsafe's own Markup.__add__/__radd__.
  AssertEquals('<b>&lt;i&gt;', RenderOf('{{ "<b>"|safe ~ "<i>" }}'));
  AssertEquals('&lt;i&gt;<b>', RenderOf('{{ "<i>" ~ "<b>"|safe }}'));
end;

procedure TTestGingerRender.TestConcatIgnoresSafetyWithAutoescapeOff;
begin
  // Upstream's "~" only routes through the Markup-aware markup_join
  // when autoescape is on; with it off, visit_Concat uses str_join,
  // a plain str()-and-concatenate that ignores Markup entirely. So
  // with Ctx.Autoescape left False (the default), a |safe operand
  // must not trigger escaping of the other side -- str_join escapes
  // nothing, Safe or not.
  Ctx.Autoescape := False;
  AssertEquals('<b><i>', RenderOf('{{ "<b>"|safe ~ "<i>" }}'));
end;

procedure TTestGingerRender.TestAddAlwaysPropagatesSafetyRegardlessOfAutoescape;
begin
  // Unlike "~", "+" always goes through Markup.__add__/__radd__ in
  // upstream, autoescape or not -- it fires whenever either operand
  // actually is Markup, which |safe produces regardless of context.
  Ctx.Autoescape := False;
  AssertEquals('<b>&lt;i&gt;', RenderOf('{{ "<b>"|safe + "<i>" }}'));
end;

procedure TTestGingerRender.TestAutoescapeUpperPreservesSafety;
begin
  // A plain (not Safe) operand still gets escaped after |upper, same
  // as before this filter existed -- |upper doesn't launder anything.
  Ctx.Autoescape := True;
  AssertEquals('&lt;B&gt;', RenderOf('{{ "<b>"|upper }}'));
  // But a |safe operand stays Safe through |upper (ADR-0022): matches
  // real Jinja, where soft_str(s).upper() on a Markup value returns
  // another Markup via Markup.upper(). Without the fix this rendered
  // "&lt;B&gt;" instead of the literal "<B>".
  AssertEquals('<B>', RenderOf('{{ "<b>"|safe|upper }}'));
  // Discriminator independent of {{ output }} escaping: "+" always
  // propagates Safe (ADR-0021), so this only comes out right if
  // |upper actually preserved Safe through to the "+".
  Ctx.Autoescape := False;
  AssertEquals('<B>&lt;i&gt;', RenderOf('{{ "<b>"|safe|upper + "<i>" }}'));
end;

procedure TTestGingerRender.TestAutoescapeLowerPreservesSafety;
begin
  Ctx.Autoescape := True;
  AssertEquals('<b>', RenderOf('{{ "<B>"|safe|lower }}'));
end;

procedure TTestGingerRender.TestAutoescapeJoinEscapesSeparatorAndItems;
begin
  Ctx.Autoescape := True;
  // A Safe separator reaches Markup.join's own escape-every-item step,
  // which escapes the plain (non-Safe) items -- not exercised by the
  // default-separator upstream port, where escaping an empty string is
  // invisible either way.
  AssertEquals('&lt;a&gt;<br>&lt;b&gt;',
    RenderOf('{{ ["<a>", "<b>"]|join("<br>"|safe) }}'));
  // A Safe item triggers `d = escape(d)` on the separator even though
  // the separator itself was never marked Safe.
  AssertEquals('<a>&lt;hr&gt;<b>',
    RenderOf('{{ ["<a>"|safe, "<b>"|safe]|join("<hr>") }}'));
end;

// do_forceescape always re-escapes the literal text, even when the input
// is already Safe -- deliberately double-escapes, matching upstream's
// own docstring ("will probably double escape variables").
procedure TTestGingerRender.TestAutoescapeForceEscapeDoubleEscapesAlreadySafe;
begin
  Ctx.Autoescape := True;
  AssertEquals('&lt;b&gt;', RenderOf('{{ ("<b>"|safe)|forceescape }}'));
  AssertEquals('&lt;b&gt;', RenderOf('{{ "<b>"|forceescape }}'));
end;

// Ground-truthed: the "old"/search argument of |replace is never escaped,
// even when the subject is Safe -- it must match the literal, unescaped
// text, or a search for "<" would never find anything inside Safe HTML.
procedure TTestGingerRender.TestAutoescapeReplaceSafeOldMatchesLiterally;
begin
  Ctx.Autoescape := True;
  AssertEquals('aX', RenderOf('{{ ("a<b>"|safe)|replace("<b>", "X") }}'));
  AssertEquals('aXb>', RenderOf('{{ ("a<b>"|safe)|replace("<", "X") }}'));
end;

// Ground-truthed: a Safe "new" forces the subject through escape() (even
// though the subject itself was never marked Safe), and the already-Safe
// replacement text is inserted literally, unescaped.
procedure TTestGingerRender.TestAutoescapeReplaceSafeNewEscapesWhenSubjectUnsafe;
begin
  Ctx.Autoescape := True;
  AssertEquals('<b>i', RenderOf('{{ "hi"|replace("h", "<b>"|safe) }}'));
end;

// Ground-truthed: a Safe subject with a plain (non-Safe) "new" escapes
// just the replacement text, keeping the rest of the subject's own text
// (and its Safe flag) untouched -- this is the case that most directly
// pins Markup.replace()'s own per-argument escaping, not do_replace's.
procedure TTestGingerRender.TestAutoescapeReplaceSafeSubjectEscapesUnsafeNew;
begin
  Ctx.Autoescape := True;
  AssertEquals('&lt;b&gt;i', RenderOf('{{ ("hi"|safe)|replace("h", "<b>") }}'));
end;

// Ground-truthed: when neither the subject nor either argument is Safe,
// |replace itself never escapes anything -- the result stays plain and
// gets escaped once, at the {{ }} output site, same as any other string.
procedure TTestGingerRender.TestAutoescapeReplacePlainEscapesAtOutputNotAtFilter;
begin
  Ctx.Autoescape := True;
  AssertEquals('&lt;b&gt;i', RenderOf('{{ "hi"|replace("h", "<b>") }}'));
  Ctx.Autoescape := False;
  AssertEquals('<b>i', RenderOf('{{ "hi"|replace("h", "<b>") }}'));
end;

// Ground-truthed: a non-negative count replaces only that many leftmost
// occurrences; count omitted (or negative) replaces every occurrence,
// matching Python's str.replace(old, new, -1).
procedure TTestGingerRender.TestReplaceCountLimitsOccurrencesAndNegativeMeansAll;
begin
  AssertEquals('XXaaargh', RenderOf('{{ "aaaaargh"|replace("a", "X", 2) }}'));
  AssertEquals('XXXXXrgh', RenderOf('{{ "aaaaargh"|replace("a", "X", -1) }}'));
end;

// Ground-truthed: Markup.strip()/center()/indent() all stay Markup, so a
// Safe subject stays Safe (renders unescaped) through each of these,
// same as |upper/|lower/|reverse above -- the original versions of these
// four filters always returned a plain (non-Safe) GingerStr, which would
// have double-escaped a Safe input instead.
procedure TTestGingerRender.TestAutoescapeTrimCenterIndentTruncatePreserveSafety;
begin
  Ctx.Autoescape := True;
  AssertEquals('<b>', RenderOf('{{ ("  <b>  "|safe)|trim }}'));
  AssertEquals('   <b>    ', RenderOf('{{ ("<b>"|safe)|center(10) }}'));
  AssertEquals('a<b>', RenderOf('{{ ("a<b>"|safe)|indent(2) }}'));
end;

// Ground-truthed: a Safe input short enough that |truncate returns it
// completely unchanged stays Safe -- this is the "most common idiom"
// case flagged in review: {{ body|safe|truncate(200) }} must not
// double-escape when nothing was actually cut. A Safe input that DOES
// get cut also stays Safe through the cut + appended "...".
procedure TTestGingerRender.TestAutoescapeTruncateUnchangedSafeInputDoesNotDoubleEscape;
begin
  Ctx.Autoescape := True;
  AssertEquals('<b>', RenderOf('{{ ("<b>"|safe)|truncate(200) }}'));
  AssertEquals('foo...', RenderOf('{{ ("foo bar baz qux <b>"|safe)|truncate(9) }}'));
end;

procedure TTestGingerRender.TestAutoescapeExactEntities;
begin
  Ctx.Autoescape := True;
  // Ginger source text: {{ '&<>\'"' }} -- a single-quoted string
  // literal containing &, <, >, an escaped (literal) ', and ". Built
  // via Chr(39) rather than doubled Pascal quotes, to keep the quoting
  // unambiguous at a glance.
  AssertEquals('&amp;&lt;&gt;&#39;&#34;', RenderOf(
    '{{ ' + Chr(39) + '&<>\' + Chr(39) + '"' + Chr(39) + ' }}'));
end;

procedure TTestGingerRender.TestUpstreamFilterEscape;
begin
  // |escape works regardless of Ctx.Autoescape -- an explicit filter
  // call, not the implicit {{ output }} site.
  AssertEquals('&lt;&#34;&gt;&amp;', RenderOf('{{ ''<">&''|escape }}'));
end;

procedure TTestGingerRender.TestUpstreamFilterSafeUnderAutoescape;
begin
  Ctx.Autoescape := True;
  AssertEquals('<div>foo</div>', RenderOf('{{ "<div>foo</div>"|safe }}'));
  AssertEquals('&lt;div&gt;foo&lt;/div&gt;', RenderOf('{{ "<div>foo</div>" }}'));
end;

procedure TTestGingerRender.TestUpstreamFilterJoin;
begin
  // test_filters.py::TestFilter.test_join, verbatim.
  Ctx.Autoescape := False;
  AssertEquals('1|2|3', RenderOf('{{ [1, 2, 3]|join("|") }}'));

  Ctx.Autoescape := True;
  AssertEquals('&lt;foo&gt;<span>foo</span>',
    RenderOf('{{ ["<foo>", "<span>foo</span>"|safe]|join }}'));
end;

procedure TTestGingerRender.TestAutoescapeFirstDropsSafeOnStringButLastKeepsIt;
begin
  // Every expected value here was produced by a real Jinja render
  // (Environment(autoescape=...), not derived by hand) -- the
  // asymmetry is surprising enough (and advisor-flagged as easy to get
  // backwards) that it needed ground truth, not just reading
  // filters.py/markupsafe.py. "first" is "next(iter(seq))" -- str's
  // own __iter__, which Markup never overrides, always yields plain
  // str characters. "last" is "next(iter(reversed(seq)))" -- str has
  // no __reversed__, so reversed() falls back to __len__/__getitem__,
  // and Markup *does* override __getitem__ (markupsafe.py:252-253) to
  // return a Markup-wrapped result. See FilterFirst/FilterLast's own
  // comments in GingerFilters.pas.
  Ctx.Autoescape := True;
  AssertEquals('&lt;', RenderOf('{{ ("<b>"|safe)|first }}'));
  AssertEquals('>', RenderOf('{{ ("<b>"|safe)|last }}'));
  AssertEquals('&gt;', RenderOf('{{ "<b>"|last }}')); // not Safe -- proves last doesn't blanket-mark everything Safe

  Ctx.Autoescape := False;
  AssertEquals('>&lt;', RenderOf('{{ ("<b>"|safe|last) + "<" }}'));
  AssertEquals('<<', RenderOf('{{ ("<b>"|safe|first) + "<" }}'));
end;

procedure TTestGingerRender.TestAutoescapeTagVolatile;
begin
  // The tag's argument is an ordinary expression, not limited to a
  // literal -- evaluated fresh at render time (upstream's "volatile"
  // case, free in a tree-walking interpreter that never bakes escaping
  // into a compiled form).
  Ctx.SetVar('foo', GingerBool(False));
  AssertEquals('<b>', RenderOf('{% autoescape foo %}{{ "<b>" }}{% endautoescape %}'));
  Ctx.SetVar('foo', GingerBool(True));
  AssertEquals('&lt;b&gt;', RenderOf('{% autoescape foo %}{{ "<b>" }}{% endautoescape %}'));
end;

procedure TTestGingerRender.TestAutoescapeLiteralNestedInsideVolatileStaysVolatile;
begin
  // advisor-found real gap in the just-committed ADR-0024: a literal
  // {% autoescape %} nested *inside* an already-volatile (non-literal
  // Expr) one must not bake a concrete lexical value -- upstream's
  // visit_EvalContextModifier only ever sets frame.eval_ctx.volatile =
  // True, never clears it back on a later literal tag
  // (compiler.py:1969-1981), so volatility is permanent for the rest
  // of that lexical subtree. A macro defined inside the nested literal
  // {% autoescape false %} here must still read the live Ctx.Autoescape
  // at call time (laDefer), not a baked False -- confirmed against a
  // real Jinja render (expected '&lt;b&gt;'); the pre-fix code baked
  // laFalse and gave '<b>' instead.
  Ctx.Autoescape := False;
  AssertEquals('&lt;b&gt;', RenderOf(
    '{% set flag = true %}{% autoescape flag %}' +
    '{% autoescape false %}{% macro m(x) %}{{ x }}{% endmacro %}' +
    '{% autoescape true %}{{ m("<b>") }}{% endautoescape %}{% endautoescape %}' +
    '{% endautoescape %}'));
end;

procedure TTestGingerRender.TestAutoescapeTagRestoresFlagWhenBodyRaises;
var
  DepthBefore: Integer;
begin
  // Same ADR-0016 bug class as every other scoped construct touching a
  // Ctx that may be reused: a raising body must not leave Ctx.Autoescape
  // stuck at whatever the tag set it to, nor leave an extra frame on
  // the stack (the PopFrame half of the same finally).
  Ctx.Autoescape := False;
  DepthBefore := Ctx.FrameDepth;
  try
    RenderOf('{% autoescape true %}{% macro m(x) %}{{ x }}{% endmacro %}{{ m() }}{% endautoescape %}');
    Fail('expected EGingerEvalError for a missing required macro argument');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerEvalError do ; // expected
  end;
  AssertEquals(False, Ctx.Autoescape);
  AssertEquals(DepthBefore, Ctx.FrameDepth);
end;

procedure TTestGingerRender.TestNestedBlockInsideAutoescapeOverriddenThroughExtendsCallsSuper;
begin
  // Confirms RegisterOwnBlocks/CollectBlocks/CheckNoDuplicateBlockNames
  // all walk into {% autoescape %}'s Body -- a block nested inside one,
  // overridden through extends, calling super() -- the exact
  // tree-walker-omission bug class that bit ADR-0012/ADR-0014.
  // ADR-0024: the base's own {% autoescape true %} wrapper no longer
  // reaches the block body at all -- every block body (primary render
  // and super() alike) resets to the render-entry baseline (here,
  // escaping off), matching upstream's independent per-block compiled
  // function (compiler.py:911-933) exactly.
  Dict.SetTemplate('base.txt',
    '{% autoescape true %}{% block body %}Base: {{ "<b>" }}{% endblock %}{% endautoescape %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block body %}Child+{{ super() }}{% endblock %}');
  AssertEquals('Child+Base: <b>', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestAutoescapeWrappingAChildsOverrideIsCollectedByExtends;
begin
  // Discriminates CollectBlocks specifically (the previous test's
  // wrapper sits in base.txt, which never reaches CollectBlocks --
  // only the extending child's own tree does). Without the
  // TGingerTplAutoescape branch there, the block nested inside the
  // child's {% autoescape %} wrapper would never be found at all, and
  // the base's own default body would render instead of the override.
  // Deliberately not asserting anything about escaping -- just that
  // the override is found.
  Dict.SetTemplate('base.txt', '{% block body %}Base{% endblock %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}' +
    '{% autoescape true %}{% block body %}Child{% endblock %}{% endautoescape %}');
  AssertEquals('Child', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestDuplicateBlockNameInsideAutoescapeRaises;
begin
  // Discriminates CheckNoDuplicateBlockNames's own Walk: one of the two
  // same-named blocks sits inside {% autoescape %}. Mirrors
  // TestDuplicateBlockNameInIfElseRaises's shape and exception check.
  try
    RenderOf('{% autoescape true %}{% block x %}A{% endblock %}{% endautoescape %}' +
      '{% block x %}B{% endblock %}');
    Fail('expected a "block defined twice" error');
  except
    on E: EAssertionFailedError do raise;
    on E: EGingerTemplateParseError do ; // expected
  end;
end;

procedure TTestGingerRender.TestMacroInsideAutoescapeDoesNotSeeAmbientLoop;
begin
  // Discriminates TplNodesReferenceName specifically: under dynamic
  // scoping, whether the macro's own frame rebinds "loop" to Undefined
  // depends entirely on TplNodesReferenceName having found the "loop"
  // reference buried inside {% autoescape %} at definition time -- the
  // call site itself doesn't care where inside the macro body the
  // reference sits. Same shape as
  // TestMacroCalledFromForBodyDoesNotSeeAmbientLoop, with the only
  // "loop" reference moved inside the tag.
  AssertEquals('[][]', RenderOf(
    '{% macro m() %}{% autoescape true %}[{{ loop.index }}]{% endautoescape %}{% endmacro %}' +
    '{% for x in [1, 2] %}{{ m() }}{% endfor %}'));
end;

procedure TTestGingerRender.TestIncludeInsideAutoescapeEscapes;
begin
  // ADR-0024: {% include %} now resets to OutermostBaseline (here,
  // False -- no caller-explicit Ctx.Autoescape, no DefaultAutoescape)
  // rather than inheriting whatever {% autoescape %} region the
  // {% include %} tag happens to sit inside dynamically -- matching
  // upstream exactly: an included template compiles independently,
  // under its own per-name eval_ctx, which main.txt's wrapping
  // {% autoescape true %} tag can never reach.
  Dict.SetTemplate('main.txt', '{% autoescape true %}{% include "p.txt" %}{% endautoescape %}');
  Dict.SetTemplate('p.txt', '{{ "<b>" }}');
  Ctx.Autoescape := False;
  AssertEquals('<b>', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestCallerInsideAutoescapeStillSeesLeakGuard;
begin
  // The macro's only caller() reference sits inside {% autoescape %} --
  // if TplNodesReferenceName didn't walk into TGingerTplAutoescape's
  // Body, UsesCaller would come back False and caller() would render
  // as Undefined's empty string instead of the call site's body.
  AssertEquals('[X]',
    RenderOf('{% macro m() %}{% autoescape true %}[{{ caller() }}]{% endautoescape %}{% endmacro %}' +
      '{% call m() %}X{% endcall %}'));
end;

procedure TTestGingerRender.TestAutoescapeTagDefinedOutsideCalledInsideUsesDefinitionSiteEscaping;
begin
  // ADR-0024 (was "...EscapesUnlikeUpstream" pre-fix): a macro defined
  // outside any {% autoescape %} tag renders unescaped when called
  // inside {% autoescape true %} -- its body's own {{ }} statements use
  // LexicalMode captured at definition (here, the escaping-off
  // baseline), matching upstream's macro_body sharing frame.eval_ctx
  // with its enclosing frame (compiler.py:614). The call's Safe-wrap
  // still reads the call site's live Ctx.Autoescape (True here), so the
  // unescaped "<b>" comes back marked Safe and is never re-escaped at
  // the outer {{ m() }} either -- the two decisions no longer collide,
  // so this is a full match to upstream now, not a kept deviation.
  Ctx.Autoescape := False;
  AssertEquals('<b>', RenderOf(
    '{% macro m() %}{{ "<b>" }}{% endmacro %}' +
    '{% autoescape true %}{{ m() }}{% endautoescape %}'));
end;

procedure TTestGingerRender.TestAutoescapeTagClosedForMacroDefinedOutsideCalledInsideFalseRegion;
begin
  // ADR-0024 fix for the gap ADR-0023 pinned as "FailsOpen...": with an
  // escaping-on baseline, a macro defined outside any {% autoescape %}
  // tag now still ESCAPES when called inside {% autoescape false %} --
  // its body's own {{ x }} uses LexicalMode captured at definition
  // (escaping-on), unaffected by the {% autoescape false %} region it's
  // merely called from inside, matching upstream exactly.
  Ctx.Autoescape := True;
  AssertEquals('&lt;b&gt;', RenderOf(
    '{% macro m(x) %}{{ x }}{% endmacro %}' +
    '{% autoescape false %}{{ m("<b>") }}{% endautoescape %}'));
end;

procedure TTestGingerRender.TestAutoescapeTagClosedForChildBlockOverrideInsideFalseRegion;
begin
  // ADR-0024 fix, same shape as the macro case, for {% block %}: with
  // an escaping-on Environment default, a child's block override now
  // still ESCAPES even though it executes while the base template's
  // {% autoescape false %} wrapper is active on Ctx -- every block body
  // resets LexicalAutoescape to BlockBaseline (escaping-on here),
  // matching upstream's independent per-block compiled function.
  Env.DefaultAutoescape := True;
  Dict.SetTemplate('base.txt',
    '{% autoescape false %}{% block body %}{% endblock %}{% endautoescape %}');
  Dict.SetTemplate('child.txt',
    '{% extends "base.txt" %}{% block body %}{{ "<b>" }}{% endblock %}');
  AssertEquals('&lt;b&gt;', Env.RenderTemplate('child.txt', Ctx));
end;

procedure TTestGingerRender.TestAutoescapeTagClosedForCallerBodyInsideFalseRegion;
begin
  // ADR-0024 fix, for caller(): upstream compiles a {% call %} site's
  // caller body via the same frame.inner()-shares-eval_ctx mechanism as
  // a macro body (compiler.py:1345-1348), so its escaping is fixed
  // where the {% call %} tag itself is written -- here, outside any
  // {% autoescape %} tag, at the escaping-on baseline. caller() now
  // uses the {% call %} site's captured LexicalMode, not whatever's
  // live inside the macro's own {% autoescape false %} region when it
  // actually runs.
  Ctx.Autoescape := True;
  AssertEquals('&lt;b&gt;', RenderOf(
    '{% macro m() %}{% autoescape false %}{{ caller() }}{% endautoescape %}{% endmacro %}' +
    '{% call m() %}{{ "<b>" }}{% endcall %}'));
end;

procedure TTestGingerRender.TestAutoescapeTagClosedForIncludeInsideFalseRegion;
begin
  // ADR-0024 fix, for {% include %}: upstream renders an included
  // template via its OWN compiled root function
  // (template.root_render_func), using that template's own per-name
  // eval_ctx -- entirely independent of whatever {% autoescape %}
  // region the {% include %} tag sits inside in the including
  // template. {% include %} now resets to OutermostBaseline (the
  // Environment's escaping-on default here), not whatever Ctx.Autoescape
  // was just changed to by main.txt's own {% autoescape false %} tag.
  // Arguably the most realistic case of the four: a trusted-HTML
  // region that includes a partial rendering user data.
  Env.DefaultAutoescape := True;
  Dict.SetTemplate('main.txt', '{% autoescape false %}{% include "p.txt" %}{% endautoescape %}');
  Dict.SetTemplate('p.txt', '{{ "<b>" }}');
  AssertEquals('&lt;b&gt;', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestAutoescapeIncludeResetsRuntimeTooNotJustLexical;
begin
  // A text producer *inside* the included template must not be
  // double-escaped: {% include %} resets Ctx.Autoescape (runtime), not
  // only Ctx.LexicalAutoescape, to OutermostBaseline -- an included
  // template gets a genuinely fresh runtime eval_ctx in upstream
  // (runtime.py:176). With only the lexical field reset, p.txt's macro
  // body would escape to "&lt;b&gt;" (lexical True) but
  // GingerTextResult would read the includer's still-live runtime
  // False and mark it not-Safe, so the outer {{ m(...) }} (lexical
  // True, not Safe) would escape a second time into
  // "&amp;lt;b&amp;gt;". Resetting both fields together avoids this.
  Env.DefaultAutoescape := True;
  Dict.SetTemplate('main.txt', '{% autoescape false %}{% include "p.txt" %}{% endautoescape %}');
  Dict.SetTemplate('p.txt', '{% macro m(x) %}{{ x }}{% endmacro %}{{ m("<b>") }}');
  AssertEquals('&lt;b&gt;', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestAutoescapeJoinInFalseRegionMacroEscapesWhenCalledFromTrueContext;
begin
  // Discriminates the two-field split itself: a macro *defined* inside
  // {% autoescape false %} (LexicalMode=laFalse) but *called* from a
  // True context. Its "join" filter call must still see the call
  // site's live Ctx.Autoescape (True, never swapped by
  // TGingerMacroCallable.Call) to escape the "<b>" item once the
  // separator-or-item-Safe rule kicks in (ADR-0022) -- a single-field
  // design that swapped Ctx.Autoescape itself for the macro body would
  // instead see the captured False here and skip escaping entirely.
  // The macro's own body statement reads EffectiveAutoescape (laFalse,
  // definition site) and does not re-escape the already-Safe result.
  // The call sits *inside* the defining {% autoescape false %}'s own
  // scope (as a sibling of the {% macro %}, nested one level further
  // in) rather than after it -- {% autoescape %} pushes its own frame
  // (ADR-0023, scoped like {% with %}), so "m" would no longer be
  // bound once that scope's PopFrame ran.
  AssertEquals('<a>, &lt;b&gt;', RenderOf(
    '{% autoescape false %}{% macro m(items) %}{{ items|join(", ") }}{% endmacro %}' +
    '{% autoescape true %}{{ m([("<a>"|safe), "<b>"]) }}{% endautoescape %}{% endautoescape %}'));
end;

procedure TTestGingerRender.TestAutoescapeNonLiteralFlagMacroUsesCallSiteNotDefinitionSite;
begin
  // Discriminates laDefer specifically: {% autoescape flag %} with a
  // non-literal Expr marks the frame volatile (upstream:
  // compiler.py:1978) rather than baking a constant, so a macro defined
  // there captures LexicalMode=laDefer, not a concrete laFalse even
  // though "flag" evaluates to False at definition time. Called from a
  // {% autoescape true %} region, its body statement falls through
  // (laDefer) to the live, call-site Ctx.Autoescape (True) and escapes
  // -- matching upstream exactly. A design that baked the definition-
  // time value regardless of volatility would render "<b>" instead.
  // Same nesting reason as the "join" test above -- the call has to
  // stay inside the defining {% autoescape flag %}'s own frame. The
  // payload is a parameter, not a literal "<b>" -- a TGingerConst
  // output could in principle fold to a compile-time value independent
  // of volatility; a Name lookup cannot, so it only ever discriminates
  // laDefer from a baked laFalse.
  AssertEquals('&lt;b&gt;', RenderOf(
    '{% set flag = false %}{% autoescape flag %}{% macro m(x) %}{{ x }}{% endmacro %}' +
    '{% autoescape true %}{{ m("<b>") }}{% endautoescape %}{% endautoescape %}'));
end;

procedure TTestGingerRender.TestAutoescapeImportClosedForFalseRegionWithExplicitCtxTrue;
begin
  // The import counterpart to
  // TestAutoescapeTagClosedForIncludeInsideFalseRegion, with a
  // caller-explicit Ctx.Autoescape := True (not DefaultAutoescape) so
  // the baseline being read is unambiguously the render's own, not a
  // vacuous pass through an environment default both sides would agree
  // on. The imported module's macro escapes because ImportModuleNamespace
  // now seeds ModuleCtx.Autoescape from OwnerCtx.OutermostBaseline
  // (True), not OwnerCtx.Autoescape's live value (False, inside
  // main.txt's own {% autoescape false %} region when the import runs).
  Env.DefaultAutoescape := False;
  Dict.SetTemplate('mod.txt', '{% macro greet() %}{{ "<b>" }}{% endmacro %}');
  Dict.SetTemplate('main.txt',
    '{% autoescape false %}{% import "mod.txt" as m %}{{ m.greet() }}{% endautoescape %}');
  Ctx.Autoescape := True;
  AssertEquals('&lt;b&gt;', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestEnvironmentDefaultAutoescapeAppliesPerRender;
begin
  Dict.SetTemplate('main.txt', '{{ "<b>" }}');
  Env.DefaultAutoescape := True;
  AssertEquals('&lt;b&gt;', Env.RenderTemplate('main.txt', Ctx));
  Env.DefaultAutoescape := False;
  AssertEquals('<b>', Env.RenderTemplate('main.txt', Ctx));
  // The environment's default can only turn escaping ON, never off: a
  // caller who already set Ctx.Autoescape := True (ADR-0021's own
  // documented recipe) keeps getting escaped output even through a
  // default-constructed (DefaultAutoescape = False) environment, and
  // the flag is restored afterwards rather than left stuck on a Ctx
  // that may be reused for the next render.
  Ctx.Autoescape := True;
  Env.DefaultAutoescape := False;
  AssertEquals('&lt;b&gt;', Env.RenderTemplate('main.txt', Ctx));
  AssertEquals(True, Ctx.Autoescape);
end;

procedure TTestGingerRender.TestUpstreamAutoescapeScopedSetting;
var
  Words: TTestStringArray;
begin
  // test_ext.py::TestAutoEscape.test_scoped_setting, verbatim --
  // compared word-by-word (SplitOnWhitespace) matching the upstream
  // assertion's own ".split() == [...]", since Ginger has no
  // trim_blocks/lstrip_blocks equivalent to the test's own indentation.
  Ctx.Autoescape := True;
  Words := SplitOnWhitespace(RenderOf(
    #10 + '        {{ "<HelloWorld>" }}' + #10 +
    '        {% autoescape false %}' + #10 +
    '            {{ "<HelloWorld>" }}' + #10 +
    '        {% endautoescape %}' + #10 +
    '        {{ "<HelloWorld>" }}' + #10 + '    '));
  AssertEquals(3, Length(Words));
  AssertEquals('&lt;HelloWorld&gt;', Words[0]);
  AssertEquals('<HelloWorld>', Words[1]);
  AssertEquals('&lt;HelloWorld&gt;', Words[2]);

  Ctx.Autoescape := False;
  Words := SplitOnWhitespace(RenderOf(
    #10 + '        {{ "<HelloWorld>" }}' + #10 +
    '        {% autoescape true %}' + #10 +
    '            {{ "<HelloWorld>" }}' + #10 +
    '        {% endautoescape %}' + #10 +
    '        {{ "<HelloWorld>" }}' + #10 + '    '));
  AssertEquals(3, Length(Words));
  AssertEquals('<HelloWorld>', Words[0]);
  AssertEquals('&lt;HelloWorld&gt;', Words[1]);
  AssertEquals('<HelloWorld>', Words[2]);
end;

procedure TTestGingerRender.TestUpstreamAutoescapeScoping;
begin
  // test_ext.py::TestAutoEscape.test_scoping, verbatim (the upstream
  // source itself has no whitespace between these tags).
  Ctx.Autoescape := False;
  Ctx.SetVar('x', GingerInt(1));
  AssertEquals('&lt;x&gt;1<y>',
    RenderOf('{% autoescape true %}{% set x = "<x>" %}{{ x }}{% endautoescape %}{{ x }}{{ "<y>" }}'));
end;

const
  // UTF-8 bytes, not source-literal characters -- a hand-rolled decoder
  // like GingerUtf8's deserves an input independent of how the compiler
  // happens to treat non-ASCII string literals (see ADR-0025: this
  // toolchain keeps UTF-8 source literals as-is, but byte escapes don't
  // rely on that, and PRIVET_LEN's assertion below would catch it if a
  // future toolchain conversion mangled a literal instead).
  PRIVET = #$D0#$BF + #$D1#$80 + #$D0#$B8 + #$D0#$B2 + #$D0#$B5 + #$D1#$82; // "привет", 6 codepoints
  PRIVET_UPPER = #$D0#$9F + #$D0#$A0 + #$D0#$98 + #$D0#$92 + #$D0#$95 + #$D0#$A2; // "ПРИВЕТ"
  CHAR_P = #$D0#$BF; // "п"
  CHAR_T = #$D1#$82; // "т"
  THUMBSUP = #$F0#$9F#$91#$8D;       // U+1F44D, 4 bytes, 1 codepoint
  SKIN_TONE = #$F0#$9F#$8F#$BD;      // U+1F3FD, 4 bytes, 1 codepoint
  COMBINING_ACUTE = #$CC#$81;        // U+0301, 2 bytes, 1 codepoint
  SHARP_S = #$C3#$9F;                // "ß", U+00DF
  DOTTED_CAPITAL_I = #$C4#$B0;       // "İ", U+0130
  DOTLESS_SMALL_I = #$C4#$B1;        // "ı", U+0131 (Turkish)

procedure TTestGingerRender.TestUtf8LengthFirstLastOnCyrillicString;
begin
  // Ground truth: real Jinja's 'привет'|length == 6, |first == 'п',
  // |last == 'т' (Python iterates by codepoint, not byte).
  AssertEquals(12, Length(PRIVET)); // sanity: source literal really is 12 UTF-8 bytes for 6 codepoints
  Ctx.SetVar('x', GingerStr(PRIVET));
  AssertEquals('6', RenderOf('{{ x|length }}'));
  AssertEquals(CHAR_P, RenderOf('{{ x|first }}'));
  AssertEquals(CHAR_T, RenderOf('{{ x|last }}'));
end;

procedure TTestGingerRender.TestUtf8IndexingOnCyrillicString;
begin
  // Ground truth: 'привет'[0] == 'п', 'привет'[-1] == 'т'.
  Ctx.SetVar('x', GingerStr(PRIVET));
  AssertEquals(CHAR_P, RenderOf('{{ x[0] }}'));
  AssertEquals(CHAR_T, RenderOf('{{ x[-1] }}'));
end;

procedure TTestGingerRender.TestUtf8ForLoopIteratesCodepoints;
begin
  // Ground truth: {% for c in 'привет' %}[{{ c }}]{% endfor %} yields
  // six single-codepoint iterations, not twelve single-byte ones.
  Ctx.SetVar('x', GingerStr(PRIVET));
  AssertEquals('[' + CHAR_P + ']' + '[' + #$D1#$80 + ']' + '[' + #$D0#$B8 + ']' +
    '[' + #$D0#$B2 + ']' + '[' + #$D0#$B5 + ']' + '[' + CHAR_T + ']',
    RenderOf('{% for c in x %}[{{ c }}]{% endfor %}'));
end;

procedure TTestGingerRender.TestUtf8LengthFirstLastOnAstralCodepoints;
begin
  // Ground truth: '👍🏽'|length == 2 (thumbs-up + skin-tone modifier,
  // each its own codepoint despite being 4 UTF-8 bytes), |first ==
  // the thumbs-up, |last == the modifier alone.
  Ctx.SetVar('x', GingerStr(THUMBSUP + SKIN_TONE));
  AssertEquals('2', RenderOf('{{ x|length }}'));
  AssertEquals(THUMBSUP, RenderOf('{{ x|first }}'));
  AssertEquals(SKIN_TONE, RenderOf('{{ x|last }}'));
end;

procedure TTestGingerRender.TestUtf8LengthFirstLastOnDecomposedAccent;
begin
  // Ground truth: 'é'|length == 2 -- Python counts codepoints,
  // not graphemes, so a base letter plus a combining accent is two
  // codepoints, not the single visual character it renders as. Pins
  // this so a later "improvement" to grapheme-aware semantics doesn't
  // silently happen.
  Ctx.SetVar('x', GingerStr('e' + COMBINING_ACUTE));
  AssertEquals('2', RenderOf('{{ x|length }}'));
  AssertEquals('e', RenderOf('{{ x|first }}'));
  AssertEquals(COMBINING_ACUTE, RenderOf('{{ x|last }}'));
end;

procedure TTestGingerRender.TestUtf8UpperLowerOnCyrillicString;
begin
  // Ground truth: 'привет'|upper == 'ПРИВЕТ', 'ПРИВЕТ'|lower == 'привет'.
  // FPC's byte-wise UpperCase/LowerCase leave non-ASCII bytes alone, so
  // this specifically exercises GingerUtf8's codepoint-based mapping.
  Ctx.SetVar('x', GingerStr(PRIVET));
  AssertEquals(PRIVET_UPPER, RenderOf('{{ x|upper }}'));
  Ctx.SetVar('x', GingerStr(PRIVET_UPPER));
  AssertEquals(PRIVET, RenderOf('{{ x|lower }}'));
end;

procedure TTestGingerRender.TestUtf8UpperAppliesSpecialCasingForSharpS;
begin
  // ADR-0026's deviation (Ginger's 'ß'|upper left ß unchanged, where
  // real Jinja gives 'SS') is closed by ADR-0030 -- renamed from
  // TestUtf8UpperDoesNotApplySpecialCasingForSharpS, which pinned the
  // old, now-incorrect behavior. See ADR-0030's own
  // TestUpperExpandsSharpSToSS for the fuller regression coverage.
  Ctx.SetVar('x', GingerStr(SHARP_S));
  AssertEquals('SS', RenderOf('{{ x|upper }}'));
end;

procedure TTestGingerRender.TestUtf8LowerAppliesSpecialCasingForDottedI;
begin
  // ADR-0026's deviation (Ginger's 'İ'|lower gave plain 'i', where
  // real Jinja gives 'i' + a combining dot above, U+0307) is closed
  // by ADR-0030 -- this is unconditional in SpecialCasing.txt (no
  // locale on the line at all), unlike 'I'/'i' themselves. Renamed
  // from TestUtf8LowerDoesNotApplySpecialCasingForDottedI, which
  // pinned the old, now-incorrect behavior.
  Ctx.SetVar('x', GingerStr(DOTTED_CAPITAL_I));
  AssertEquals('i' + #$CC#$87, RenderOf('{{ x|lower }}')); // i + combining dot above (U+0307)
end;

procedure TTestGingerRender.TestTurkishLocaleDottedICapitalLowersWithoutExtraDot;
begin
  // Under tr/az, İ|lower stays the single character 'i' -- the
  // SpecialCasing.txt line for İ under tr/az gives plain 'i' with no
  // extra combining dot, unlike the unconditional default line above.
  // This already worked before ADR-0030 (the default simple mapping
  // happened to coincide with the tr/az-correct answer); this test
  // pins that ADR-0030's new unconditional expansion doesn't leak
  // into the tr/az locale and add a stray dot where one shouldn't be.
  Ctx.Locale := 'tr';
  Ctx.SetVar('x', GingerStr(DOTTED_CAPITAL_I));
  AssertEquals('i', RenderOf('{{ x|lower }}'));
end;

procedure TTestGingerRender.TestUtf8UpperLowerUseDefaultNotTurkishLocaleCasing;
begin
  // Pins the Locale = '' (default) case specifically -- see ADR-0027's
  // TestTurkishLocaleUpperLowerAppliesException for the Locale = 'tr'
  // case, which asserts the opposite pairing on purpose. The classic
  // "Turkish I problem": a Turkish-locale upper/lower maps plain ASCII
  // 'i' to dotted 'İ' and 'I' to dotless 'ı'. Ground-truthed against
  // real Jinja: with no locale in play, it does NOT do this -- 'i'|upper
  // == plain 'I' and 'I'|lower == plain 'i', the same locale-independent
  // default-Unicode-casing result FPC's unicodedata unit gives without
  // being told otherwise. This matches upstream exactly (unlike the
  // ß/İ-lower cases above, which don't), so if this test ever starts
  // failing with Ctx.Locale left at its default '', it means a locale
  // dependency crept into the default path -- not that it needs
  // "fixing" to be Turkish by default.
  Ctx.SetVar('x', GingerStr('i'));
  AssertEquals('I', RenderOf('{{ x|upper }}'));
  Ctx.SetVar('x', GingerStr('I'));
  AssertEquals('i', RenderOf('{{ x|lower }}'));
  // Turkish dotless small ı also uppercases to plain 'I', not to
  // itself and not to dotted 'İ' -- same default-casing rule.
  Ctx.SetVar('x', GingerStr(DOTLESS_SMALL_I));
  AssertEquals('I', RenderOf('{{ x|upper }}'));
end;

procedure TTestGingerRender.TestTurkishLocaleUpperLowerAppliesException;
begin
  // ADR-0027: Ctx.Locale := 'tr' is a deliberate Ginger-only extension
  // -- no upstream Jinja equivalent to ground-truth against (Python's
  // str.upper()/lower() take no locale argument at all). Expected
  // values come straight from Unicode's SpecialCasing.txt "tr"
  // condition: plain ASCII 'i' uppers to dotted 'İ' (U+0130), not
  // plain 'I'; plain ASCII 'I' lowers to dotless 'ı' (U+0131), not
  // plain 'i' -- the opposite pairing from TestUtf8UpperLowerUseDefaultNotTurkishLocaleCasing
  // above, which pins the Locale = '' case.
  Ctx.Locale := 'tr';
  Ctx.SetVar('x', GingerStr('i'));
  AssertEquals(DOTTED_CAPITAL_I, RenderOf('{{ x|upper }}'));
  Ctx.SetVar('x', GingerStr('I'));
  AssertEquals(DOTLESS_SMALL_I, RenderOf('{{ x|lower }}'));
  // Uppercase 'TR' is accepted too.
  Ctx.Locale := 'TR';
  Ctx.SetVar('x', GingerStr('i'));
  AssertEquals(DOTTED_CAPITAL_I, RenderOf('{{ x|upper }}'));
end;

procedure TTestGingerRender.TestTurkishLocaleDoesNotAffectOtherLetters;
begin
  // The Turkish exception is specifically for ASCII I/i -- it must not
  // change how any other letter (including the already-distinct
  // Turkish letters İ/ı themselves, or unrelated Cyrillic) cases.
  Ctx.Locale := 'tr';
  Ctx.SetVar('x', GingerStr(PRIVET));
  AssertEquals(PRIVET_UPPER, RenderOf('{{ x|upper }}'));
  Ctx.SetVar('x', GingerStr(DOTTED_CAPITAL_I));
  AssertEquals('i', RenderOf('{{ x|lower }}')); // unchanged from the Locale = '' case
  Ctx.SetVar('x', GingerStr(DOTLESS_SMALL_I));
  AssertEquals('I', RenderOf('{{ x|upper }}')); // unchanged from the Locale = '' case
end;

procedure TTestGingerRender.TestEmptyLocaleStillUsesDefaultCasing;
begin
  // Ctx.Locale defaults to '' (object fields are zero-initialized), so
  // every template that never sets it keeps the Locale = '' behavior
  // pinned by TestUtf8UpperLowerUseDefaultNotTurkishLocaleCasing --
  // this just confirms a freshly-created Ctx (as SetUp makes for every
  // test) really does default that way, rather than assuming it.
  AssertEquals('', Ctx.Locale);
  Ctx.SetVar('x', GingerStr('i'));
  AssertEquals('I', RenderOf('{{ x|upper }}'));
end;

procedure TTestGingerRender.TestTurkishLocaleCapitalIBeforeCombiningDotLowersWithoutTheDot;
begin
  // SpecialCasing.txt: 0049's tr/az lower mapping to 'ı' only applies
  // "Not_Before_Dot" -- when 'I' is immediately followed by a combining
  // dot above (U+0307), that condition fails, so 'I' falls through to
  // its plain default lower ('i'), and the dot itself is separately
  // deleted by its own "After_I" condition on that same locale. So
  // "I" + U+0307 lowers to a single plain 'i', not 'ı' + U+0307 and
  // not 'i' + U+0307.
  Ctx.Locale := 'tr';
  // Negative control: COMBINING_ACUTE is U+0301, not the specific
  // U+0307 the rule looks for, so 'I' must still take the ordinary
  // ı-mapping and the accent passes through untouched.
  Ctx.SetVar('x', GingerStr('I' + COMBINING_ACUTE));
  AssertEquals(DOTLESS_SMALL_I + COMBINING_ACUTE, RenderOf('{{ x|lower }}'));
  // The actual rule: 'I' immediately before U+0307 COMBINING DOT ABOVE.
  Ctx.SetVar('x', GingerStr('I' + #$CC#$87));
  AssertEquals('i', RenderOf('{{ x|lower }}'));
end;

procedure TTestGingerRender.TestAzeriLocaleIsAcceptedLikeTurkish;
begin
  // SpecialCasing.txt's "az" lines are identical to its "tr" lines for
  // every codepoint this ADR implements -- same exceptions apply.
  Ctx.Locale := 'az';
  Ctx.SetVar('x', GingerStr('i'));
  AssertEquals(DOTTED_CAPITAL_I, RenderOf('{{ x|upper }}'));
  Ctx.SetVar('x', GingerStr('I'));
  AssertEquals(DOTLESS_SMALL_I, RenderOf('{{ x|lower }}'));
end;

procedure TTestGingerRender.TestLocaleWithRegionSubtagIsNormalized;
begin
  // A real locale API is more likely to hand back 'tr-TR' or 'tr_TR'
  // than the bare 'tr' this ADR's other tests use directly -- both
  // must still be recognized as Turkish.
  Ctx.Locale := 'tr-TR';
  Ctx.SetVar('x', GingerStr('i'));
  AssertEquals(DOTTED_CAPITAL_I, RenderOf('{{ x|upper }}'));
  Ctx.Locale := 'tr_TR';
  AssertEquals(DOTTED_CAPITAL_I, RenderOf('{{ x|upper }}'));
end;

procedure TTestGingerRender.TestLocalePropagatesThroughImport;
begin
  // Same bug class ADR-0024 already fixed for Autoescape: a {% import %}
  // renders the module on its own throwaway Ctx, which must inherit
  // Locale from the importer rather than defaulting to ''.
  Ctx.Locale := 'tr';
  Dict.SetTemplate('m.txt', '{% set t = "i"|upper %}');
  Dict.SetTemplate('main.txt', '{% import "m.txt" as m %}{{ m.t }}');
  AssertEquals(DOTTED_CAPITAL_I, Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestLithuanianLowerInsertsDotAboveBeforeAccent;
begin
  // SpecialCasing.txt 'lt' More_Above: capital I immediately followed
  // by a combining mark of class Above (here, combining acute, CCC
  // 230 -- confirmed via unicodedata.GetProps this session) lowers to
  // 'i' + an explicit combining dot above, inserted before the accent,
  // so the dot isn't visually lost under it.
  Ctx.Locale := 'lt';
  Ctx.SetVar('x', GingerStr('I' + COMBINING_ACUTE));
  AssertEquals('i' + #$CC#$87 + COMBINING_ACUTE, RenderOf('{{ x|lower }}'));
  // Same rule applies to capital J.
  Ctx.SetVar('x', GingerStr('J' + COMBINING_ACUTE));
  AssertEquals('j' + #$CC#$87 + COMBINING_ACUTE, RenderOf('{{ x|lower }}'));
end;

procedure TTestGingerRender.TestLithuanianLowerDoesNotInsertDotWithoutAFollowingAccent;
begin
  // Without a following Above-class mark, plain 'I' lowers normally --
  // no dot inserted, same as the Locale = '' default.
  Ctx.Locale := 'lt';
  Ctx.SetVar('x', GingerStr('I'));
  AssertEquals('i', RenderOf('{{ x|lower }}'));
  Ctx.SetVar('x', GingerStr('Isla')); // a plain word, no combining mark anywhere
  AssertEquals('isla', RenderOf('{{ x|lower }}'));
end;

procedure TTestGingerRender.TestLithuanianPrecomposedAccentedCapitalILowersUnconditionally;
begin
  // Ì/Í/Ĩ (precomposed capital I with grave/acute/tilde) always
  // decompose to i + dot above + the accent under 'lt', unconditionally
  // -- not just when some other mark happens to follow.
  Ctx.Locale := 'lt';
  Ctx.SetVar('x', GingerStr(#$C3#$8C)); // Ì, U+00CC
  AssertEquals('i' + #$CC#$87 + #$CC#$80, RenderOf('{{ x|lower }}'));
end;

procedure TTestGingerRender.TestLithuanianUpperDeletesRedundantDotAboveAfterSoftDottedBase;
begin
  // The reverse direction: a combining dot above immediately following
  // one of the soft-dotted base letters this ADR covers (i/j) is
  // redundant once uppercased (the uppercase letter carries no dot to
  // disambiguate), so 'lt' deletes it.
  Ctx.Locale := 'lt';
  Ctx.SetVar('x', GingerStr('i' + #$CC#$87));
  AssertEquals('I', RenderOf('{{ x|upper }}'));
  Ctx.SetVar('x', GingerStr('j' + #$CC#$87));
  AssertEquals('J', RenderOf('{{ x|upper }}'));
end;

procedure TTestGingerRender.TestLithuanianOgonekLetterLowersWithDotUnderMoreAbove;
begin
  // Į (capital I WITH OGONEK, U+012E) is its own SpecialCasing 'lt'
  // line, not a decomposed I + combining ogonek -- same More_Above
  // condition as plain I/J: lowers with an inserted dot only when
  // immediately followed by an Above-class mark.
  Ctx.Locale := 'lt';
  Ctx.SetVar('x', GingerStr(#$C4#$AE + COMBINING_ACUTE)); // Į + acute
  AssertEquals(#$C4#$AF + #$CC#$87 + COMBINING_ACUTE, RenderOf('{{ x|lower }}'));
  Ctx.SetVar('x', GingerStr(#$C4#$AE)); // Į alone, no following mark
  AssertEquals(#$C4#$AF, RenderOf('{{ x|lower }}'));
end;

procedure TTestGingerRender.TestLithuanianUpperWithoutLtLocaleKeepsDotAbove;
begin
  // Control: outside Locale = 'lt', the dot-deletion-after-soft-dotted
  // rule must not fire -- 'i' + combining dot above uppercases to 'I'
  // plus the dot carried through as its own mark, same as Locale = ''.
  Ctx.SetVar('x', GingerStr('i' + #$CC#$87));
  AssertEquals('I' + #$CC#$87, RenderOf('{{ x|upper }}'));
end;

procedure TTestGingerRender.TestUtf8InvalidByteIsPassedThroughAsOneUnit;
const
  // 'a' + a lone UTF-8 continuation byte ($B5 on its own is never a
  // valid lead byte) + 'b'. Python's str can never contain this --
  // it's already-decoded Unicode by the time Jinja sees it -- so
  // these expected values come from ADR-0025's own stated policy
  // (treat an invalid byte as its own one-byte unit, pass it through
  // unchanged, never reinterpret it as some other codepoint -- see
  // GingerUtf8.Utf8MapCase's comment for why that matters for
  // |upper/|lower specifically), not from a harness run.
  MIXED = 'a' + #$B5 + 'b';
begin
  Ctx.SetVar('x', GingerStr(MIXED));
  AssertEquals('3', RenderOf('{{ x|length }}'));
  AssertEquals('a', RenderOf('{{ x|first }}'));
  AssertEquals('b', RenderOf('{{ x|last }}'));
  AssertEquals('[a][' + #$B5 + '][b]', RenderOf('{% for c in x %}[{{ c }}]{% endfor %}'));
  // Only the valid ASCII runs ('a', 'b') case-map; the invalid byte in
  // between is copied through verbatim, not reinterpreted as some
  // other codepoint and case-mapped into something unrelated.
  AssertEquals('A' + #$B5 + 'B', RenderOf('{{ x|upper }}'));

  // $F4 $90 $80 $80 looks like a well-formed 4-byte lead-plus-3-continuation
  // sequence, but $F4's first continuation byte must be $80-$8F (anything
  // higher decodes above Unicode's U+10FFFF ceiling) -- $90 is out of
  // that range, so this is 4 separate invalid one-byte units, not one
  // 4-byte codepoint.
  Ctx.SetVar('x', GingerStr(#$F4#$90#$80#$80));
  AssertEquals('4', RenderOf('{{ x|length }}'));
  AssertEquals(#$F4#$90#$80#$80, RenderOf('{{ x|upper }}'));
end;

procedure TTestGingerRender.TestUtf8OverlongEncodingDoesNotBypassEscaping;
begin
  // Security-relevant, not just a correctness nicety: $E0 $80 $BC looks
  // like a well-formed 3-byte sequence, but it's an *overlong* encoding
  // of plain ASCII '<' (U+003C), which must only ever be encoded as the
  // single byte $3C. GingerEscapeHtml (ADR-0021) works at the byte
  // level, so if DecodeOne accepted this as a valid 3-byte codepoint,
  // |e (seeing no literal '<' byte) would mark it Safe, and a later
  // |upper would then decode it to a raw, unescaped '<' -- turning
  // attacker-controlled "harmless-looking" bytes into markup after
  // escaping already ran. Caught in review before this ADR was
  // committed, not found as a later bug. DecodeOne must reject this
  // lead/continuation combination outright (rather than just checking
  // the lead byte's range), so it's 3 separate invalid one-byte units,
  // never decoded as U+003C.
  Ctx.Autoescape := True;
  Ctx.SetVar('x', GingerStr(#$E0#$80#$BC));
  AssertEquals(#$E0#$80#$BC, RenderOf('{{ (x|e)|upper }}'));
end;

procedure TTestGingerRender.TestUtf8NonAsciiTemplateSourceLiteralIsCodepointAware;
begin
  // Every other UTF-8 test above goes through Ctx.SetVar -- this one
  // puts the Cyrillic bytes directly in the template *source* instead,
  // covering the lexer's own string-literal path (GingerExprLexer),
  // which nothing above exercises.
  AssertEquals('6', RenderOf('{{ "' + PRIVET + '"|length }}'));
  AssertEquals(PRIVET_UPPER, RenderOf('{{ "' + PRIVET + '"|upper }}'));
end;

procedure TTestGingerRender.TestIndexingPreservesSafeLikeLast;
begin
  // Found while harnessing ADR-0025's work, not part of it: s[i] goes
  // through the same Markup.__getitem__ override (markupsafe.py:252-253)
  // that makes |last keep Safe (ADR-0021's follow-up). Confirmed
  // against a real Jinja render: ("<b>"|safe)[0] renders '<' under
  // autoescape, "<b>"[0] renders '&lt;'.
  Ctx.Autoescape := True;
  AssertEquals('<', RenderOf('{{ ("<b>"|safe)[0] }}'));
  AssertEquals('&lt;', RenderOf('{{ "<b>"[0] }}'));
  AssertEquals('>', RenderOf('{{ ("<b>"|safe)[-1] }}'));
  AssertEquals('&gt;', RenderOf('{{ "<b>"[-1] }}'));
end;

procedure TTestGingerRender.TestCapitalizeUppersFirstCharLowersRest;
begin
  // Ground-truthed against real Jinja's str.capitalize() semantics:
  // only the very first character of the whole string changes case;
  // a non-letter first character (space) is a no-op, same as upstream.
  AssertEquals('Hello world', RenderOf('{{ "HELLO WORLD"|capitalize }}'));
  AssertEquals('  spaced', RenderOf('{{ "  SPACED"|capitalize }}'));
end;

procedure TTestGingerRender.TestTitleUppersFirstCharOfEachWord;
begin
  AssertEquals('Hello World', RenderOf('{{ "hello world"|title }}'));
  AssertEquals('All Caps Here', RenderOf('{{ "ALL CAPS here"|title }}'));
end;

procedure TTestGingerRender.TestTitleSplitsOnHyphenAndBracketDelimiters;
begin
  // Ground-truthed against real Jinja: |title splits on runs of
  // '-'/whitespace/'('/'{'/'['/'<' (upstream's _word_beginning_split_re),
  // not just whitespace -- "foo-bar" title-cases both halves, and an
  // apostrophe is NOT a delimiter ("don't" stays one word).
  AssertEquals('Foo-Bar', RenderOf('{{ "foo-bar"|title }}'));
  AssertEquals('Don''t Stop', RenderOf('{{ "don''t stop"|title }}'));
  // '(', '{', '[' are also delimiters, which splits "a[b](c{d" into
  // one-letter-plus-punctuation tokens -- surprising but real upstream
  // behavior, reproduced exactly rather than "fixed" to look sensible.
  // ('<' is a delimiter too, exercised by TestCapitalizePreservesSafeButTitleDropsIt's
  // "<b>hello world</b>" input, not here.)
  AssertEquals('A[B](C{D', RenderOf('{{ "a[b](c{d"|title }}'));
end;

procedure TTestGingerRender.TestCapitalizeUsesTrueTitlecaseForDigraph;
begin
  // The Serbian/Croatian "remember that" item from ADR-0027, finally
  // closed: the precomposed lowercase 'lj' digraph (U+01C9) capitalizes
  // to the true titlecase form 'Lj' (U+01C8, first-component-capital
  // only), not the all-caps 'LJ' (U+01C7) -- ground-truthed against
  // real Python's str.capitalize(), which uses Unicode's titlecase
  // mapping for the first character specifically, not plain upper().
  Ctx.SetVar('x', GingerStr(#$C7#$89 + 'ubav')); // lj + "ubav"
  AssertEquals(#$C7#$88 + 'ubav', RenderOf('{{ x|capitalize }}')); // Lj + "ubav"
end;

procedure TTestGingerRender.TestTitleUsesPlainUppercaseForDigraphNotTitlecase;
begin
  // The flip side, also ground-truthed: upstream's |title filter (unlike
  // |capitalize) genuinely uses item[0].upper(), not a true titlecase
  // mapping, per word -- so |title on the same digraph gives the
  // all-caps form 'LJ' (U+01C7), not 'Lj'. A real upstream quirk/asymmetry
  // between the two filters, reproduced here rather than "fixed".
  Ctx.SetVar('x', GingerStr(#$C7#$89 + 'ubav')); // lj + "ubav"
  AssertEquals(#$C7#$87 + 'ubav', RenderOf('{{ x|title }}')); // LJ + "ubav"
end;

procedure TTestGingerRender.TestCapitalizePreservesSafeButTitleDropsIt;
begin
  // Ground-truthed against real Jinja under autoescape: |capitalize
  // preserves Safe (Markup.capitalize() wraps its result back in
  // Markup), |title does not (its word-splitting regex always returns
  // plain str pieces, even for Markup input) -- the two filters
  // genuinely disagree on this, same asymmetry class as ADR-0022's
  // first/last finding.
  Ctx.Autoescape := True;
  AssertEquals('<b>hello world</b>',
    RenderOf('{{ ("<b>hello world</b>"|safe)|capitalize }}'));
  AssertEquals('&lt;B&gt;hello World&lt;/b&gt;',
    RenderOf('{{ ("<b>hello world</b>"|safe)|title }}'));
end;

procedure TTestGingerRender.TestCapitalizeAppliesLocaleToFirstChar;
begin
  // Ginger-only extension beyond upstream (which has no locale
  // parameter for |capitalize at all) -- consistent with ADR-0027
  // threading Ctx.Locale through |upper/|lower: the first character's
  // case mapping honors the Turkish exception too.
  Ctx.Locale := 'tr';
  AssertEquals(#$C4#$B0 + 'stanbul', RenderOf('{{ "istanbul"|capitalize }}')); // İstanbul
end;

procedure TTestGingerRender.TestCapitalizeOnEmptyStringReturnsEmpty;
begin
  AssertEquals('', RenderOf('{{ ""|capitalize }}'));
  AssertEquals('', RenderOf('{{ ""|title }}'));
end;

procedure TTestGingerRender.TestTitleDoesNotTreatNonAsciiSpaceAsADelimiter;
begin
  // Documented limitation (ADR-0029 Consequences): upstream's \s treats
  // U+00A0 (non-breaking space) as a word boundary -- ground-truthed,
  // real Jinja renders "hello world"|title as "Hello World".
  // Ginger's byte-level delimiter scan only sees ASCII bytes, so the
  // NBSP's UTF-8 continuation byte never matches IsTitleDelimByte and
  // the whole "hello<NBSP>world" is one token -- pinning the *current*
  // (non-upstream-matching) output, not the eventually-correct one.
  Ctx.SetVar('x', GingerStr('hello' + #$C2#$A0 + 'world'));
  AssertEquals('Hello' + #$C2#$A0 + 'world', RenderOf('{{ x|title }}'));
end;

procedure TTestGingerRender.TestLowerAppliesFinalSigmaAtWordEnd;
begin
  // "ΑΣ"|lower -> "ας": Σ preceded by cased Α, nothing follows.
  // Ground-truthed: "ΑΣ".lower() == "ας" in real Python.
  Ctx.SetVar('x', GingerStr(#$CE#$91 + #$CE#$A3)); // ΑΣ
  AssertEquals(#$CE#$B1 + #$CF#$82, RenderOf('{{ x|lower }}')); // ας
end;

procedure TTestGingerRender.TestLowerGivesPlainSigmaAtWordStart;
begin
  // A lone Σ has nothing preceding it, so it is not "preceded by a
  // cased letter" -- plain σ, not ς. Ground-truthed: "Σ".lower() == "σ".
  Ctx.SetVar('x', GingerStr(#$CE#$A3)); // Σ
  AssertEquals(#$CF#$83, RenderOf('{{ x|lower }}')); // σ
end;

procedure TTestGingerRender.TestLowerAppliesFinalSigmaBeforeNonCasedChar;
begin
  // "ΑΣ."|lower -> "ας.": final sigma applies when Σ is followed only
  // by case-ignorable characters (here, just '.', itself one of
  // IsCaseIgnorableForFinalSigma's explicit exceptions) before the end
  // of the string -- not only at the true end with nothing at all
  // following.
  Ctx.SetVar('x', GingerStr(#$CE#$91 + #$CE#$A3 + '.')); // ΑΣ.
  AssertEquals(#$CE#$B1 + #$CF#$82 + '.', RenderOf('{{ x|lower }}')); // ας.
end;

procedure TTestGingerRender.TestLowerSkipsCaseIgnorableWhenScanningForward;
begin
  // "ΑΣ'Β"|lower -> "ασ'β", plain σ: the apostrophe between Σ and Β is
  // case-ignorable, so the forward scan skips past it and still finds
  // the cased Β beyond it -- final sigma must NOT apply here, unlike
  // the "ΑΣ." case above where nothing cased follows the ignorable
  // character. Ground-truthed: "ΑΣ'Β".lower() == "ασ'β" in real Python.
  Ctx.SetVar('x', GingerStr(#$CE#$91 + #$CE#$A3 + '''' + #$CE#$92)); // ΑΣ'Β
  AssertEquals(#$CE#$B1 + #$CF#$83 + '''' + #$CE#$B2, RenderOf('{{ x|lower }}')); // ασ'β
end;

procedure TTestGingerRender.TestTitleResetsFinalSigmaContextAtWordStart;
begin
  // "ΑΣ"|title -> "Ασ", NOT "Ας": |title strips the word's own first
  // codepoint into its own uppercase step, so the remainder ("Σ" alone)
  // is lowered with no preceding context at all -- a real upstream
  // quirk (do_title's item[1:].lower() is an isolated slice too),
  // reproduced here rather than fixed. Ground-truthed directly against
  // real Jinja: Template('{{ x|title }}').render(x="ΑΣ") == "Ασ".
  Ctx.SetVar('x', GingerStr(#$CE#$91 + #$CE#$A3)); // ΑΣ
  AssertEquals(#$CE#$91 + #$CF#$83, RenderOf('{{ x|title }}')); // Ασ (plain σ)
end;

procedure TTestGingerRender.TestTurkishLocaleCapitalizeRemainderStillAppliesIBeforeDotException;
begin
  // Regression guard (ADR-0030): an earlier version of the final-sigma
  // context fix re-ran the first codepoint through Utf8LowerCase to
  // measure and strip it, which corrupted locale exceptions whose
  // result depends on what FOLLOWS the first codepoint, not just its
  // own value. Here, the Turkish 'I' + combining dot above (U+0307)
  // in the REMAINDER must still collapse to a single plain 'i' (dot
  // deleted), exactly as TestLithuanianLowerInsertsDotAboveBeforeAccent's
  // sibling test family already pins for |lower directly.
  Ctx.Locale := 'tr';
  Ctx.SetVar('x', GingerStr('x' + 'I' + #$CC#$87 + 'stanbul'));
  AssertEquals('Xistanbul', RenderOf('{{ x|capitalize }}'));
end;

procedure TTestGingerRender.TestLithuanianLocaleCapitalizeRemainderStillInsertsDotAboveBeforeAccent;
begin
  // Same regression guard, Lithuanian side: 'I' + combining acute in
  // the remainder must still gain an explicit combining dot above
  // (inserted before the accent) under 'lt', not have that insertion
  // silently dropped or duplicated by the context-seeding fix.
  Ctx.Locale := 'lt';
  Ctx.SetVar('x', GingerStr('x' + 'I' + COMBINING_ACUTE));
  AssertEquals('Xi' + #$CC#$87 + COMBINING_ACUTE, RenderOf('{{ x|capitalize }}'));
end;

procedure TTestGingerRender.TestCapitalizeAppliesFinalSigmaAcrossRemainder;
begin
  // Same input through |capitalize gives a DIFFERENT result, "Ας" not
  // "Ασ": real str.capitalize() lowers the whole remainder as a slice
  // of the ORIGINAL string, so the first letter is still visible as
  // preceding context to the Final_Sigma scan. Ground-truthed directly:
  // "ΑΣ".capitalize() == "Ας". This is the asymmetry the first draft of
  // this test pair missed by using an input ("δΑΣ") where both filters
  // happened to agree -- see ADR-0030.
  Ctx.SetVar('x', GingerStr(#$CE#$91 + #$CE#$A3)); // ΑΣ
  AssertEquals(#$CE#$91 + #$CF#$82, RenderOf('{{ x|capitalize }}')); // Ας (final ς)
end;

procedure TTestGingerRender.TestUpperExpandsSharpSToSS;
begin
  // "straße"|upper -> "STRASSE": ß expands to two characters.
  // Ground-truthed: 'straße'.upper() == 'STRASSE' in real Python.
  Ctx.SetVar('x', GingerStr('stra' + #$C3#$9F + 'e')); // straße
  AssertEquals('STRASSE', RenderOf('{{ x|upper }}'));
end;

procedure TTestGingerRender.TestCapitalizeExpandsSharpSToSs;
begin
  // "ßa"|capitalize -> "Ssa": capitalize's own titlecase form for ß,
  // distinct from |upper's "SS". Ground-truthed in ADR-0029's own
  // investigation: 'ßa'.capitalize() == 'Ssa' in real Python.
  Ctx.SetVar('x', GingerStr(#$C3#$9F + 'a')); // ßa
  AssertEquals('Ssa', RenderOf('{{ x|capitalize }}'));
end;

procedure TTestGingerRender.TestLowerLeavesSharpSUnchanged;
begin
  // ß is already lowercase; |lower must not touch it even though
  // |upper now expands it -- a regression guard so a future change to
  // the ToUpper branch can't bleed into the ToUpper=False path too.
  Ctx.SetVar('x', GingerStr('stra' + #$C3#$9F + 'e')); // straße
  AssertEquals('stra' + #$C3#$9F + 'e', RenderOf('{{ x|lower }}'));
end;

procedure TTestGingerRender.TestTitleWithTitlecaseWordsFlagUsesTrueTitlecaseForDigraph;
begin
  // ADR-0031: the deliberate opt-in divergence -- with the flag on,
  // |title capitalizes each word the way |capitalize does, so the
  // lowercase "lj" digraph (U+01C9) now titlecases to "Lj" (U+01C8),
  // NOT upstream's all-caps "LJ" (U+01C7, still what the flag-off
  // TestTitleUsesPlainUppercaseForDigraphNotTitlecase test pins).
  Ctx.TitlecaseWords := True;
  Ctx.SetVar('x', GingerStr(#$C7#$89 + 'ubav')); // lj + "ubav"
  AssertEquals(#$C7#$88 + 'ubav', RenderOf('{{ x|title }}')); // Lj + "ubav"
end;

procedure TTestGingerRender.TestTitleWithTitlecaseWordsFlagExpandsSharpSLikeCapitalize;
begin
  // Ground-truthed via the opt-in oracle
  // (''.join(w.capitalize() for w in re.split(...) if w)): "ßa"
  // becomes "Ssa", not upstream |title's "SSa".
  Ctx.TitlecaseWords := True;
  Ctx.SetVar('x', GingerStr(#$C3#$9F + 'a')); // ßa
  AssertEquals('Ssa', RenderOf('{{ x|title }}'));
end;

procedure TTestGingerRender.TestTitleWithFlagOffStillExpandsSharpSLikeUpstream;
begin
  // Flag-off guard for the previous test: "ßa"|title with the flag at
  // its default False must keep matching upstream's "SSa" (plain
  // |upper's expansion applied to the first letter only), not jump to
  // the opt-in "Ssa" -- ground-truthed against real Jinja, see
  // ADR-0031's Context.
  Ctx.SetVar('x', GingerStr(#$C3#$9F + 'a')); // ßa
  AssertEquals('SSa', RenderOf('{{ x|title }}'));
end;

procedure TTestGingerRender.TestTitleWithTitlecaseWordsFlagAppliesFinalSigmaPerWord;
begin
  // "ΩΣ"|title under the flag delegates the whole (single-word) token
  // to |capitalize's own Final_Sigma-aware remainder lowering, giving
  // "Ως" -- not upstream |title's "Ωσ" (ground-truthed via the same
  // oracle). ας/ως are ordinary Greek words, so this isn't just a
  // digraph curiosity.
  Ctx.TitlecaseWords := True;
  Ctx.SetVar('x', GingerStr(#$CE#$A9 + #$CE#$A3)); // ΩΣ
  AssertEquals(#$CE#$A9 + #$CF#$82, RenderOf('{{ x|title }}')); // Ως
end;

procedure TTestGingerRender.TestDutchLocaleTitleCapitalizesIJDigraphAtWordStart;
begin
  // ADR-0031's own specified rule (no upstream/Python oracle exists
  // for Dutch): ASCII "ij" at a word's start capitalizes both letters.
  Ctx.Locale := 'nl';
  Ctx.SetVar('x', GingerStr('ijssel'));
  AssertEquals('IJssel', RenderOf('{{ x|title }}'));
end;

procedure TTestGingerRender.TestDutchLocaleTitleIsCaseInsensitiveOnTheIJDigraph;
begin
  Ctx.Locale := 'nl';
  Ctx.SetVar('x', GingerStr('IJSSEL'));
  AssertEquals('IJssel', RenderOf('{{ x|title }}'));
  Ctx.SetVar('x', GingerStr('Ijssel'));
  AssertEquals('IJssel', RenderOf('{{ x|title }}'));
end;

procedure TTestGingerRender.TestDutchLocaleTitleAppliesIJRuleToEveryWord;
begin
  // Each hyphen-delimited word gets the rule applied independently.
  Ctx.Locale := 'nl';
  Ctx.SetVar('x', GingerStr('ijs-ijzer'));
  AssertEquals('IJs-IJzer', RenderOf('{{ x|title }}'));
end;

procedure TTestGingerRender.TestDutchLocaleTitleDoesNotCombineIJAcrossAHyphen;
begin
  // "i" and "j" split into two separate one-letter tokens by the
  // hyphen delimiter BEFORE the digraph check ever runs, so they must
  // never be mistaken for the "ij" digraph.
  Ctx.Locale := 'nl';
  Ctx.SetVar('x', GingerStr('i-j'));
  AssertEquals('I-J', RenderOf('{{ x|title }}'));
end;

procedure TTestGingerRender.TestDutchLocaleTitleDoesNotApplyIJRuleMidWord;
begin
  // The rule only fires at a word's own start, not wherever "ij"
  // happens to appear inside one. Ground-truthed via the opt-in
  // oracle regardless (no upstream Dutch concept exists either way):
  // "bijna"|title stays "Bijna", not "BIJna".
  Ctx.Locale := 'nl';
  Ctx.SetVar('x', GingerStr('bijna'));
  AssertEquals('Bijna', RenderOf('{{ x|title }}'));
end;

procedure TTestGingerRender.TestDutchLocaleDoesNotDoubleHandlePrecomposedIJDigraph;
begin
  // The precomposed ĳ (U+0133) already round-trips through
  // unicodedata's ordinary 1:1 case mapping (ground-truthed:
  // 'ĳssel'.upper() == 'ĲSSEL' in real Python) -- StartsWithDutchIJ's
  // byte-level check must never match its UTF-8 bytes, or this would
  // get title-cased twice over (once as the precomposed codepoint,
  // once again as if it were the two-letter digraph).
  Ctx.Locale := 'nl';
  Ctx.SetVar('x', GingerStr(#$C4#$B3 + 'ssel')); // ĳ + "ssel"
  AssertEquals(#$C4#$B2 + 'ssel', RenderOf('{{ x|title }}')); // Ĳ + "ssel"
end;

procedure TTestGingerRender.TestDutchLocaleCapitalizeAppliesIJRuleToo;
begin
  // The Dutch rule is read by Utf8Capitalize directly, independent of
  // |title and of Ctx.TitlecaseWords.
  Ctx.Locale := 'nl';
  Ctx.SetVar('x', GingerStr('ijssel'));
  AssertEquals('IJssel', RenderOf('{{ x|capitalize }}'));
end;

procedure TTestGingerRender.TestTitlecaseWordsFlagWithoutDutchLocaleDoesNotApplyIJRule;
begin
  // The two opt-ins are genuinely independent in the OTHER direction
  // too: TitlecaseWords alone, with Locale left at its default '',
  // must NOT trigger the Dutch digraph rule -- "ijssel"|title gives
  // plain "Ijssel" (ground-truthed via the opt-in oracle: plain ASCII
  // 'i' has no titlecase override, so this happens to match upstream's
  // own answer too, but for a different reason -- the digraph rule
  // never even runs here).
  Ctx.TitlecaseWords := True;
  Ctx.SetVar('x', GingerStr('ijssel'));
  AssertEquals('Ijssel', RenderOf('{{ x|title }}'));
end;

procedure TTestGingerRender.TestLocalePropagatesTitlecaseWordsThroughImport;
begin
  // Same bug class ADR-0027 found for Locale (and fixed): a
  // {% import %} renders the module on its own throwaway Ctx, which
  // must inherit TitlecaseWords from the importer rather than
  // defaulting to False.
  Ctx.TitlecaseWords := True;
  Dict.SetTemplate('m.txt', '{% set t = ("' + #$C7#$89 + 'ubav")|title %}');
  Dict.SetTemplate('main.txt', '{% import "m.txt" as m %}{{ m.t }}');
  AssertEquals(#$C7#$88 + 'ubav', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestRangeTwoArgIteratesHalfOpenInterval;
begin
  AssertEquals('123', RenderOf('{% for i in range(1, 4) %}{{ i }}{% endfor %}'));
end;

procedure TTestGingerRender.TestRangeSingleArgStartsAtZero;
begin
  AssertEquals('0', RenderOf('{% for i in range(3) %}{% if loop.first %}{{ i }}{% endif %}{% endfor %}'));
  AssertEquals('3', RenderOf('{{ range(3)|length }}'));
end;

procedure TTestGingerRender.TestRangeNegativeStepCountsDown;
begin
  // Ground-truthed: range(5, 0, -2) -> [5, 3, 1].
  AssertEquals('531', RenderOf('{% for i in range(5, 0, -2) %}{{ i }}{% endfor %}'));
end;

procedure TTestGingerRender.TestRangeZeroStepRaises;
begin
  // Upstream: ValueError "range() arg 3 must not be zero".
  try
    RenderOf('{{ range(1, 5, 0) }}');
    Fail('expected range() with a zero step to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do ; // expected
  end;
end;

procedure TTestGingerRender.TestRangeContextVarShadowsGlobal;
begin
  // Ground-truthed: render(range="shadowed") makes "{{ range }}" print
  // "shadowed", not the builtin -- context always wins over a global of
  // the same name (GingerEval.pas only falls through to GingerLookupGlobal
  // when Ctx.GetVar found nothing bound).
  Ctx.SetVar('range', GingerStr('shadowed'));
  AssertEquals('shadowed', RenderOf('{{ range }}'));
end;

procedure TTestGingerRender.TestDictGlobalFromKeywordArgs;
begin
  AssertEquals('12', RenderOf('{% set d = dict(a=1, b=2) %}{{ d.a }}{{ d.b }}'));
end;

procedure TTestGingerRender.TestDictGlobalCopiesAMappingArgument;
begin
  AssertEquals('1', RenderOf('{% set src = {"x": 1} %}{% set d = dict(src) %}{{ d.x }}'));
end;

procedure TTestGingerRender.TestCyclerNextCyclesThroughItemsInOrder;
begin
  AssertEquals('aba', RenderOf(
    '{% set c = cycler("a", "b") %}{{ c.next() }}{{ c.next() }}{{ c.next() }}'));
end;

procedure TTestGingerRender.TestCyclerCurrentIsLiveNotASnapshotTakenAtCreation;
begin
  // Ground-truthed: upstream's Cycler.current is a real @property
  // (items[pos], read live), not a value fixed when cycler() was first
  // called -- "{{ c.next() }}{{ c.current }}" prints "ab", not "aa".
  // This is a real discriminator: a stored-at-creation snapshot would
  // print "aa" here, not "ab".
  AssertEquals('ab', RenderOf(
    '{% set c = cycler("a", "b") %}{{ c.next() }}{{ c.current }}'));
end;

procedure TTestGingerRender.TestCyclerResetReturnsNoneAndRestartsPosition;
begin
  // Ground-truthed: reset() returns None (not '', not the cycler
  // itself) -- "{{ c.reset() }}" literally prints "None" -- and restarts
  // .current/.next() back at the first item.
  AssertEquals('aNonea', RenderOf(
    '{% set c = cycler("a", "b") %}{{ c.next() }}{{ c.reset() }}{{ c.current }}'));
end;

procedure TTestGingerRender.TestCyclerWithNoItemsRaises;
begin
  // Asserts the actual raise site (cycler()'s own explicit guard), not
  // merely "some exception happened" -- without the guard, Pos mod 0
  // inside NextFn would also raise (EDivByZero), which would make this
  // test pass for the wrong reason if the guard were ever removed.
  try
    RenderOf('{% set c = cycler() %}{{ c.next() }}');
    Fail('expected cycler() with no items to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      AssertTrue('expected the error message to mention "cycler", got: ' + E.Message,
        Pos('cycler', E.Message) > 0);
  end;
end;

procedure TTestGingerRender.TestCyclerCurrentCalledExplicitlyRaises;
begin
  // "current" is a plain attribute upstream (a real @property), not a
  // method -- c.current() auto-invokes via GetAttr first (AutoInvoke),
  // leaving the Call site nothing gvCallable to actually call.
  try
    RenderOf('{% set c = cycler("a", "b") %}{{ c.current() }}');
    Fail('expected calling c.current() to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do ; // expected: "function calls are not supported yet"
  end;
end;

procedure TTestGingerRender.TestJoinerFirstCallIsEmptyThenReturnsSeparator;
begin
  AssertEquals('a, b, c', RenderOf(
    '{% set j = joiner(", ") %}{{ j() }}a{{ j() }}b{{ j() }}c'));
end;

procedure TTestGingerRender.TestJoinerDefaultSeparatorIsCommaSpace;
begin
  AssertEquals('a, b', RenderOf('{% set j = joiner() %}{{ j() }}a{{ j() }}b'));
end;

procedure TTestGingerRender.TestJoinerSafeSeparatorStaysSafeUnderAutoescape;
begin
  // Ground-truthed: Joiner.__call__ returns self.sep UNCHANGED -- a
  // Markup separator stays Markup/unescaped all the way through, even
  // though the joined text around it ("a"/"b") is still plain and would
  // be escaped if it contained markup itself.
  Ctx.Autoescape := True;
  AssertEquals('a<br>b', RenderOf(
    '{% set j = joiner("<br>"|safe) %}{{ j() }}a{{ j() }}b'));
end;

procedure TTestGingerRender.TestRangeIsDefined;
begin
  AssertEquals('True', RenderOf('{{ range is defined }}'));
end;

procedure TTestGingerRender.TestRangeAsAFirstClassValuePassedAround;
begin
  // Ground-truthed: "{% set r = range %}{{ r(3)|length }}" -> "3" --
  // the global resolves to a real value, not a parser-level special
  // case tied to the literal spelling "range(...)".
  AssertEquals('3', RenderOf('{% set r = range %}{{ r(3)|length }}'));
end;

procedure TTestGingerRender.TestRangeDisplaysAsAPlainListNotUpstreamsRangeRepr;
begin
  // Pins the documented display deviation (ADR-0038): upstream's
  // range(3) is a real Python range object whose repr is
  // "range(0, 3)"; Ginger materializes eagerly into a gvList, which
  // prints as "[0, 1, 2]" instead.
  AssertEquals('[0, 1, 2]', RenderOf('{{ range(3) }}'));
end;

procedure TTestGingerRender.TestRangeRejectsAFloatArgument;
begin
  // Ground-truthed: upstream's range(2.5) raises "'float' object cannot
  // be interpreted as an integer" -- range() does no numeric coercion.
  try
    RenderOf('{{ range(2.5) }}');
    Fail('expected range() with a float argument to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do ; // expected
  end;
end;

procedure TTestGingerRender.TestImportedModuleLevelCyclerSurvivesModuleCtxBeingFreed;
begin
  // The module itself holds the cycler ({% set c = cycler(...) %} at
  // module top level) and the IMPORTER calls .next()/.current via
  // "m.c" -- ImportModuleNamespace tears down its own throwaway
  // ModuleCtx right after rendering the module, so this only works if
  // the TGingerGlobalBinder/cycler's lifetime doesn't depend on that
  // Ctx surviving.
  Dict.SetTemplate('mod.txt', '{% set c = cycler(1, 2, 3) %}');
  Dict.SetTemplate('main.txt',
    '{% import "mod.txt" as m %}{{ m.c.next() }}{{ m.c.next() }}{{ m.c.current }}');
  AssertEquals('123', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestFromImportedModuleLevelCyclerSurvivesModuleCtxBeingFreed;
begin
  Dict.SetTemplate('mod.txt', '{% set c = cycler(1, 2, 3) %}');
  Dict.SetTemplate('main.txt',
    '{% from "mod.txt" import c %}{{ c.next() }}{{ c.next() }}{{ c.current }}');
  AssertEquals('123', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestImportedCyclerFactoryCalledByImporterStillWorks;
begin
  // Here the module exports the "cycler" GLOBAL ITSELF (re-bound to a
  // module-level name, "mk"), and the IMPORTER is the one that calls
  // it -- a different shape from the above (there, the module calls
  // cycler() and only the already-built result crosses the import
  // boundary; here, the not-yet-called factory itself does).
  Dict.SetTemplate('mod.txt', '{% set mk = cycler %}');
  Dict.SetTemplate('main.txt',
    '{% import "mod.txt" as m %}{% set c = m.mk(1, 2) %}{{ c.next() }}{{ c.next() }}{{ c.next() }}');
  AssertEquals('121', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestNamespaceSurvivesForLoop;
begin
  // Ground-truthed: the canonical idiom -- a namespace's attribute
  // mutation survives a {% for %} body's frame pop, unlike a plain
  // {% set %} inside the loop (which would leak-scope to the
  // enclosing frame instead of accumulating per-iteration mutation
  // of a SHARED object).
  AssertEquals('6', RenderOf(
    '{% set ns = namespace(total=0) %}' +
    '{% for i in [1, 2, 3] %}{% set ns.total = ns.total + i %}{% endfor %}' +
    '{{ ns.total }}'));
end;

procedure TTestGingerRender.TestNamespaceSettingNewAttributeNotGivenAtConstruction;
begin
  AssertEquals('5', RenderOf(
    '{% set ns = namespace() %}{% set ns.x = 5 %}{{ ns.x }}'));
end;

procedure TTestGingerRender.TestNamespaceReadingUnsetAttributeIsUndefined;
begin
  // Ground-truthed: reading an attribute never set on the namespace
  // is Undefined (renders empty), same lenient behavior as a dict
  // GetAttr miss -- not a raise.
  AssertEquals('', RenderOf('{% set ns = namespace() %}{{ ns.missing }}'));
end;

procedure TTestGingerRender.TestNamespaceAccumulatesAcrossNestedForLoops;
begin
  AssertEquals('12', RenderOf(
    '{% set ns = namespace(total=0) %}' +
    '{% for i in [1, 2] %}{% for j in [1, 2] %}' +
    '{% set ns.total = ns.total + i + j %}' +
    '{% endfor %}{% endfor %}' +
    '{{ ns.total }}'));
end;

procedure TTestGingerRender.TestNamespaceBlockFormSetOnAttribute;
begin
  // Ground-truthed: "{% set ns.body %}hi{% endset %}" works just like
  // the plain block-form {% set %}, just targeting an attribute.
  AssertEquals('hi', RenderOf(
    '{% set ns = namespace() %}{% set ns.body %}hi{% endset %}{{ ns.body }}'));
end;

procedure TTestGingerRender.TestNamespaceTwoInstancesAreIndependent;
begin
  AssertEquals('1|2', RenderOf(
    '{% set a = namespace(x=1) %}{% set b = namespace(x=2) %}' +
    '{{ a.x }}|{{ b.x }}'));
end;

procedure TTestGingerRender.TestNamespaceNestedAttributeTargetIsAParseError;
var
  Nodes: TGingerTplNodeArray;
begin
  // Ground-truthed: upstream itself only allows a single dot level in
  // a {% set %} attribute target -- "{% set ns.a.b = 2 %}" is a real
  // PARSE-TIME error there too, not something Ginger is narrower on.
  // Calls GingerParseTemplate directly (not RenderOf) so this actually
  // pins the raise to parse time, not merely "some exception fired
  // somewhere between parsing and rendering".
  try
    Nodes := GingerParseTemplate('{% set ns.a.b = 2 %}');
    FreeTplNodes(Nodes);
    Fail('expected "set ns.a.b = ..." to raise a parse error');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do ;
  end;
end;

procedure TTestGingerRender.TestNamespaceSetAttributeOnNonNamespaceRaises;
begin
  // Ground-truthed: assigning an attribute on a value that isn't a
  // namespace raises TemplateRuntimeError("cannot assign attribute on
  // non-namespace object") upstream, at RENDER time (the target name
  // is resolved before the error can be known, so this can't be a
  // parse-time check).
  try
    RenderOf('{% set ns = 5 %}{% set ns.x = 1 %}');
    Fail('expected setting an attribute on a non-namespace value to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      AssertTrue('expected the error message to mention "namespace", got: ' + E.Message,
        Pos('namespace', E.Message) > 0);
  end;
end;

procedure TTestGingerRender.TestNamespaceSetAttributeOnUnboundNameRaises;
begin
  try
    RenderOf('{% set ns.x = 1 %}');
    Fail('expected setting an attribute on an unbound name to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      AssertTrue('expected the error message to mention "namespace", got: ' + E.Message,
        Pos('namespace', E.Message) > 0);
  end;
end;

procedure TTestGingerRender.TestNamespaceWithDoesNotScopeAttributeMutation;
begin
  // Ground-truthed: {% with %} scopes plain {% set %} bindings, but
  // NOT a namespace attribute mutation -- the mutation is to the
  // shared object itself, not a new binding in the with-frame, so it
  // persists after {% endwith %}.
  AssertEquals('5', RenderOf(
    '{% set ns = namespace(x=0) %}' +
    '{% with %}{% set ns.x = 5 %}{% endwith %}' +
    '{{ ns.x }}'));
end;

procedure TTestGingerRender.TestNamespacePositionalMappingConstructor;
begin
  // Ground-truthed: namespace(src) copies a mapping argument, same as
  // dict(src); kwargs still win over it on a key collision.
  AssertEquals('1|9', RenderOf(
    '{% set ns = namespace({"a": 1, "b": 2}, b=9) %}{{ ns.a }}|{{ ns.b }}'));
end;

procedure TTestGingerRender.TestNamespaceRhsSelfReferenceWorks;
begin
  AssertEquals('6', RenderOf(
    '{% set ns = namespace(x=5) %}{% set ns.x = ns.x + 1 %}{{ ns.x }}'));
end;

procedure TTestGingerRender.TestNamespaceIsTruthyEvenWhenEmpty;
begin
  // Ground-truthed: unlike an empty dict, an empty namespace() is
  // still truthy -- Namespace is a plain class (no Mapping base at
  // all), so it gets object's default truthiness.
  AssertEquals('yes', RenderOf(
    '{% set ns = namespace() %}{{ "yes" if ns else "no" }}'));
end;

procedure TTestGingerRender.TestNamespaceEqualityIsIdentityNotValue;
begin
  AssertEquals('False|True', RenderOf(
    '{% set a = namespace(x=1) %}{% set b = namespace(x=1) %}{% set c = a %}' +
    '{{ a == b }}|{{ a == c }}'));
end;

procedure TTestGingerRender.TestNamespaceReprFormat;
begin
  AssertEquals('<Namespace {''a'': 1}>', RenderOf(
    '{% set ns = namespace(a=1) %}{{ ns }}'));
end;

procedure TTestGingerRender.TestNamespaceIndexingFallsBackToAttributeAccess;
begin
  // Ground-truthed: Namespace has no __getitem__ of its own, so
  // Environment.getitem falls back to getattr -- "ns['a']" prints "1"
  // upstream, same as "ns.a".
  AssertEquals('1', RenderOf('{% set ns = namespace(a=1) %}{{ ns["a"] }}'));
end;

procedure TTestGingerRender.TestNamespaceAttributeSurvivesCreatingForFramePopping;
begin
  // The inner namespace() call resolves -- and, before the ADR-0039
  // fix, would have been OWNED -- inside the {% for %} body's own
  // frame, which pops at {% endfor %}. Reading ns.inner.x afterward
  // only works if the inner namespace object's lifetime was actually
  // tied to the whole render, not to that now-popped loop frame.
  AssertEquals('1', RenderOf(
    '{% set ns = namespace() %}' +
    '{% for i in [1] %}{% set ns.inner = namespace(x=1) %}{% endfor %}' +
    '{{ ns.inner.x }}'));
end;

procedure TTestGingerRender.TestCyclerAssignedOntoNamespaceSurvivesCreatingWithFramePopping;
begin
  // Same hazard as above, through {% with %} instead of {% for %},
  // and through cycler() instead of namespace() -- ADR-0038's Binder
  // ownership fix needed to cover every global that can be stored
  // somewhere outliving its own creating frame, not just namespace().
  AssertEquals('1', RenderOf(
    '{% set ns = namespace() %}' +
    '{% with %}{% set ns.c = cycler(1, 2) %}{% endwith %}' +
    '{{ ns.c.next() }}'));
end;

procedure TTestGingerRender.TestNamespaceExportedThroughImportSurvivesModuleCtxBeingFreed;
begin
  // Same shape as ADR-0038's own import-boundary cycler tests: a
  // module-level namespace, exported via {% from import %}, must keep
  // working after the module's own throwaway render context (where
  // namespace() actually resolved and its Binder would have been
  // owned, pre-fix) is torn down right after rendering.
  Dict.SetTemplate('mod.txt', '{% set ns = namespace(x=1) %}');
  Dict.SetTemplate('main.txt',
    '{% from "mod.txt" import ns %}{% set ns.x = 5 %}{{ ns.x }}');
  AssertEquals('5', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestGlobalBinderDoesNotAccumulateOnCallersPersistentFrame;
var
  Owned: TGingerObjectArray;
  I: Integer;
begin
  // Ctx.SetVar before any render auto-pushes frame 0 as THIS CALLER's
  // own persistent frame (the common real-usage shape: populate
  // context variables, then render) -- a render's own Binders must
  // land on the render-scoped frame RenderTemplate/RenderOf itself
  // pushes, not pile up here where they'd outlive the render and
  // every render after it.
  Ctx.SetVar('x', GingerInt(1));
  RenderOf('{% set c = cycler(1, 2) %}{{ c.next() }}');
  Owned := Ctx.TakeOwnedObjects(0);
  for I := 0 to High(Owned) do
    Owned[I].Free;
  AssertEquals(0, Length(Owned));
end;

procedure TTestGingerRender.TestImportedCyclerAssignedOntoNamespaceSurvivesImportingForFramePopping;
begin
  // ImportModuleNamespace re-owns a module's harvested objects under
  // OwnerCtx -- if it did so at OwnerCtx's current (innermost) frame
  // instead of OwnerCtx's own root frame, a cycler re-exported through
  // {% from import %} from INSIDE a {% for %} body would dangle the
  // moment that for-loop frame pops, same as the direct (non-import)
  // case TestCyclerAssignedOntoNamespaceSurvivesCreatingWithFramePopping
  // already pins.
  Dict.SetTemplate('mod.txt', '{% set c = cycler(1, 2) %}');
  Dict.SetTemplate('main.txt',
    '{% set ns = namespace() %}' +
    '{% for i in [1] %}{% from "mod.txt" import c %}{% set ns.c = c %}{% endfor %}' +
    '{{ ns.c.next() }}');
  AssertEquals('1', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestCyclerPassedIntoMacroAndAssignedOntoNamespaceSurvivesMacroReturn;
begin
  // A cycler passed as a macro argument and assigned onto a namespace
  // attribute inside the macro body must survive the macro's own
  // frame popping when the macro call returns.
  AssertEquals('1', RenderOf(
    '{% macro fill(n, c) %}{% set n.c = c %}{% endmacro %}' +
    '{% set ns = namespace() %}{{ fill(ns, cycler(1, 2)) }}{{ ns.c.next() }}'));
end;

procedure TTestGingerRender.TestCyclerCreatedInlineInsideMacroAndAssignedOntoNamespaceSurvivesMacroReturn;
begin
  AssertEquals('1', RenderOf(
    '{% macro fill(n) %}{% set n.c = cycler(1, 2) %}{% endmacro %}' +
    '{% set ns = namespace() %}{{ fill(ns) }}{{ ns.c.next() }}'));
end;

procedure TTestGingerRender.TestCyclerCreatedInsideImportedMacroAndAssignedOntoNamespaceSurvivesMacroReturn;
begin
  Dict.SetTemplate('mod.txt',
    '{% macro fill(n) %}{% set n.c = cycler(1, 2) %}{% endmacro %}');
  Dict.SetTemplate('main.txt',
    '{% from "mod.txt" import fill %}{% set ns = namespace() %}{{ fill(ns) }}{{ ns.c.next() }}');
  AssertEquals('1', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestCyclerCreatedInsideImportedMacroSurvivesWithCallersPersistentFrame;
begin
  Dict.SetTemplate('mod.txt',
    '{% macro fill(n) %}{% set n.c = cycler(1, 2) %}{% endmacro %}');
  Dict.SetTemplate('main.txt',
    '{% from "mod.txt" import fill %}{% set ns = namespace() %}{{ fill(ns) }}{{ ns.c.next() }}');
  Ctx.SetVar('x', GingerInt(1));
  AssertEquals('1', Env.RenderTemplate('main.txt', Ctx));
end;

procedure TTestGingerRender.TestSelfReferentialNamespaceReprDoesNotRecurseForever;
begin
  // Ground-truthed: a namespace holding a reference to itself doesn't
  // make upstream's own dict-style repr recurse forever either --
  // "<Namespace {'me': <Namespace {...}>}>", detected re-entry into
  // the SAME object, not a RecursionError.
  AssertEquals('<Namespace {''me'': <Namespace {...}>}>', RenderOf(
    '{% set ns = namespace() %}{% set ns.me = ns %}{{ ns }}'));
end;

procedure TTestGingerRender.TestMacroMutatesPassedInNamespaceVisibleAfterCall;
begin
  // Pins namespace()'s defining reference semantics across a call
  // boundary: a macro mutating an attribute on a namespace passed in
  // as an argument mutates the caller's own object, visible after the
  // macro call returns -- not a copy-in/copy-out parameter.
  AssertEquals('5', RenderOf(
    '{% macro bump(n) %}{% set n.x = 5 %}{% endmacro %}' +
    '{% set ns = namespace(x=0) %}{{ bump(ns) }}{{ ns.x }}'));
end;

// test_tests.py::TestTestsCase.test_equalto, verbatim.
procedure TTestGingerRender.TestUpstreamEqualToTest;
begin
  Ctx.SetVar('foo', GingerInt(12));
  Ctx.SetVar('bar', GingerStr('baz'));
  AssertEquals('True|False|True|True|False|True|True|False', RenderOf(
    '{{ foo is eq 12 }}|' +
    '{{ foo is eq 0 }}|' +
    '{{ foo is eq (3 * 4) }}|' +
    '{{ bar is eq "baz" }}|' +
    '{{ bar is eq "zab" }}|' +
    '{{ bar is eq ("ba" + "z") }}|' +
    '{{ bar is eq bar }}|' +
    '{{ bar is eq foo }}'));
end;

// test_tests.py::TestTestsCase.test_compare_aliases, verbatim (all 12
// parametrized cases collapsed into one render since Ginger's test
// harness is per-expression, not pytest-parametrized).
procedure TTestGingerRender.TestUpstreamCompareAliasesTest;
begin
  AssertEquals('True', RenderOf('{{ 2 is eq 2 }}'));
  AssertEquals('False', RenderOf('{{ 2 is eq 3 }}'));
  AssertEquals('True', RenderOf('{{ 2 is ne 3 }}'));
  AssertEquals('False', RenderOf('{{ 2 is ne 2 }}'));
  AssertEquals('True', RenderOf('{{ 2 is lt 3 }}'));
  AssertEquals('False', RenderOf('{{ 2 is lt 2 }}'));
  AssertEquals('True', RenderOf('{{ 2 is le 2 }}'));
  AssertEquals('False', RenderOf('{{ 2 is le 1 }}'));
  AssertEquals('True', RenderOf('{{ 2 is gt 1 }}'));
  AssertEquals('False', RenderOf('{{ 2 is gt 2 }}'));
  AssertEquals('True', RenderOf('{{ 2 is ge 2 }}'));
  AssertEquals('False', RenderOf('{{ 2 is ge 3 }}'));
end;

// test_tests.py::TestTestsCase.test_sameas, verbatim.
procedure TTestGingerRender.TestUpstreamSameAsTest;
begin
  Ctx.SetVar('foo', GingerBool(False));
  AssertEquals('True|False', RenderOf(
    '{{ foo is sameas false }}|{{ 0 is sameas false }}'));
end;

// test_tests.py::TestTestsCase.test_no_paren_for_arg1, verbatim.
procedure TTestGingerRender.TestUpstreamSameAsNoParenForArg1;
begin
  Ctx.SetVar('foo', GingerNone);
  AssertEquals('True', RenderOf('{{ foo is sameas none }}'));
end;

// test_tests.py::TestTestsCase.test_escaped, verbatim -- real
// autoescape on, y bound through GingerSafeStr the way Markup(...)
// marks a value pre-escaped upstream.
procedure TTestGingerRender.TestUpstreamEscapedTest;
begin
  Ctx.Autoescape := True;
  Ctx.SetVar('x', GingerStr('foo'));
  Ctx.SetVar('y', GingerSafeStr('foo'));
  AssertEquals('False|True', RenderOf('{{ x is escaped }}|{{ y is escaped }}'));
end;

// test_tests.py::TestTestsCase.test_greaterthan, verbatim.
procedure TTestGingerRender.TestUpstreamGreaterThanTest;
begin
  AssertEquals('True|False', RenderOf(
    '{{ 1 is greaterthan 0 }}|{{ 0 is greaterthan 1 }}'));
end;

// test_tests.py::TestTestsCase.test_lessthan, verbatim.
procedure TTestGingerRender.TestUpstreamLessThanTest;
begin
  AssertEquals('True|False', RenderOf(
    '{{ 0 is lessthan 1 }}|{{ 1 is lessthan 0 }}'));
end;

// test_tests.py::TestTestsCase.test_in -- verbatim except for a space
// before the closing "}}" on the two dict-literal cases. Ground-truthed
// (ADR-0040) that upstream parses "{{ ... {"foo": 1}}}" (dict literal
// immediately followed by "}}", no space) fine, but trying that exact
// text against Ginger raises EGingerParseError ("expected \",\" but
// found \"\"") -- a real pre-existing tag-lexer brace-depth gap, out of
// this ADR's scope, logged in Consequences. Not pinned with its own
// test here: the parse failure itself leaks (GingerParser's dict-
// literal error path doesn't free the partially-built nodes before
// the exception propagates) -- a second, separate pre-existing bug
// that would otherwise make this ADR's own test run start leaking.
procedure TTestGingerRender.TestUpstreamInTest;
begin
  AssertEquals('True|True|False|True|False|True|False|True|False', RenderOf(
    '{{ "o" is in "foo" }}|' +
    '{{ "foo" is in "foo" }}|' +
    '{{ "b" is in "foo" }}|' +
    '{{ 1 is in ((1, 2)) }}|' +
    '{{ 3 is in ((1, 2)) }}|' +
    '{{ 1 is in [1, 2] }}|' +
    '{{ 3 is in [1, 2] }}|' +
    '{{ "foo" is in {"foo": 1}}}|' +
    '{{ "baz" is in {"bar": 1}}}'));
end;

procedure TTestGingerRender.TestMalformedDictLiteralInsideIsTestRaisesWithoutLeaking;
begin
  try
    RenderOf('{{ "foo" is in {"foo": 1 2} }}');
    Fail('expected the malformed dict literal to raise a parse error');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      AssertEquals('Ginger: expected "," but found "2"', E.Message);
  end;
end;

procedure TTestGingerRender.TestRawTagRendersBodyUnparsed;
begin
  // Ground-truthed: jinja2 '{% raw %}{{ 1 + 1 }} {% if x %}y{% endif
  // %}{% endraw %}'.render() == '{{ 1 + 1 }} {% if x %}y{% endif %}'.
  AssertEquals('{{ 1 + 1 }} {% if x %}y{% endif %}',
    RenderOf('{% raw %}{{ 1 + 1 }} {% if x %}y{% endif %}{% endraw %}'));
end;

procedure TTestGingerRender.TestFilterBlockAppliesFilterToRenderedBodyText;
begin
  // Ground-truthed: jinja2 '{% filter upper %}hello {{ name }}{%
  // endfilter %}'.render(name='bob') == 'HELLO BOB'.
  Ctx.SetVar('name', GingerStr('bob'));
  AssertEquals('HELLO BOB', RenderOf('{% filter upper %}hello {{ name }}{% endfilter %}'));
end;

procedure TTestGingerRender.TestFilterBlockChainsFiltersLeftToRight;
begin
  // Ground-truthed: jinja2 '{% filter upper|trim %}  hello  {%
  // endfilter %}'.render() == 'HELLO' -- trim applied to upper's result,
  // not the other way around.
  AssertEquals('HELLO', RenderOf('{% filter upper|trim %}  hello  {% endfilter %}'));
end;

procedure TTestGingerRender.TestFilterBlockFilterArgument;
begin
  // Ground-truthed: jinja2 '{% filter replace("a", "b") %}banana{%
  // endfilter %}'.render() == 'bbnbnb'.
  AssertEquals('bbnbnb', RenderOf('{% filter replace("a", "b") %}banana{% endfilter %}'));
end;

procedure TTestGingerRender.TestFilterBlockResultWrittenRawNeverReescaped;
begin
  // Ground-truthed against jinja2.Environment(autoescape=True):
  // '{% filter upper %}<b>hi</b>{% endfilter %}'.render() == '<B>HI</B>'
  // -- the literal body text is plain (never Safe-marked; only real
  // expressions get that), and the filtered result is written RAW
  // regardless of autoescape (compiler.py's visit_FilterBlock has no
  // finalize/escape step at all, unlike {{ }}'s own output path) -- so
  // it is never escaped a second time either.
  Ctx.Autoescape := True;
  AssertEquals('<B>HI</B>', RenderOf('{% filter upper %}<b>hi</b>{% endfilter %}'));
end;

procedure TTestGingerRender.TestFilterBlockBodyExpressionsStillEscapeNormally;
begin
  // Ground-truthed against jinja2.Environment(autoescape=True):
  // '{% filter upper %}{{ x }}{% endfilter %}'.render(x='<b>hi</b>') ==
  // '&LT;B&GT;HI&LT;/B&GT;' -- "{{ x }}" inside Body escapes normally
  // (ordinary nested-output path, unaffected by the filter block), and
  // "upper" then uppercases the already-escaped entities too; the
  // *already-Safe* result is Safe-wrap-preserved through "upper" and so
  // is NOT re-escaped by the filter block's own raw write.
  Ctx.Autoescape := True;
  Ctx.SetVar('x', GingerStr('<b>hi</b>'));
  AssertEquals('&LT;B&GT;HI&LT;/B&GT;', RenderOf('{% filter upper %}{{ x }}{% endfilter %}'));
end;

procedure TTestGingerRender.TestCallDynArgsUnpacksListIntoPositional;
begin
  Ctx.SetVar('lst', GingerList([GingerInt(1), GingerInt(2), GingerInt(3)]));
  AssertEquals('1-2-3', RenderOf(
    '{% macro m(a, b, c) %}{{ a }}-{{ b }}-{{ c }}{% endmacro %}{{ m(*lst) }}'));
end;

procedure TTestGingerRender.TestCallDynArgsAppendsAfterExplicitPositional;
begin
  // Ground-truthed: f(1, *args) with args=[2] renders the same as
  // f(1, 2) -- *args's items are appended after explicit positional
  // args, not prepended.
  Ctx.SetVar('lst', GingerList([GingerInt(2), GingerInt(3)]));
  AssertEquals('1-2-3', RenderOf(
    '{% macro m(a, b, c) %}{{ a }}-{{ b }}-{{ c }}{% endmacro %}{{ m(1, *lst) }}'));
end;

procedure TTestGingerRender.TestCallDynKwargsMergesIntoKeywordArgs;
var
  D: TGingerValue;
begin
  D := GingerEmptyDict;
  D := GingerDictSet(D, 'b', GingerInt(2));
  D := GingerDictSet(D, 'c', GingerInt(3));
  Ctx.SetVar('kw', D);
  AssertEquals('1-2-3', RenderOf(
    '{% macro m(a, b=0, c=0) %}{{ a }}-{{ b }}-{{ c }}{% endmacro %}{{ m(1, **kw) }}'));
end;

procedure TTestGingerRender.TestCallDynArgsAndDynKwargsCombinedCatchAll;
var
  D: TGingerValue;
begin
  // Ground-truthed against a real Jinja render: a macro's catch-all
  // varargs/kwargs (ADR-0010) sees exactly what *args/**kwargs unpacked
  // at the call site, same as any other call -- (1, 2, 3)|{'x': 1, 'y': 2}.
  Ctx.SetVar('args', GingerList([GingerInt(1), GingerInt(2), GingerInt(3)]));
  D := GingerEmptyDict;
  D := GingerDictSet(D, 'x', GingerInt(1));
  D := GingerDictSet(D, 'y', GingerInt(2));
  Ctx.SetVar('kw', D);
  AssertEquals('[1, 2, 3]|{''x'': 1, ''y'': 2}', RenderOf(
    '{% macro m() %}{{ varargs }}|{{ kwargs }}{% endmacro %}{{ m(*args, **kw) }}'));
end;

procedure TTestGingerRender.TestCallDynArgsOnDictUnpacksKeys;
var
  D: TGingerValue;
begin
  // *d on a dict unpacks its keys (insertion order), same convention
  // GingerIterableToItems already uses for "{% for %}" -- ground-truthed:
  // f(*d) with d={'a':1,'b':2} renders the same as f('a', 'b').
  D := GingerEmptyDict;
  D := GingerDictSet(D, 'a', GingerInt(1));
  D := GingerDictSet(D, 'b', GingerInt(2));
  Ctx.SetVar('d', D);
  AssertEquals('a-b', RenderOf(
    '{% macro m(x, y) %}{{ x }}-{{ y }}{% endmacro %}{{ m(*d) }}'));
end;

procedure TTestGingerRender.TestCallDynArgsOnStringUnpacksChars;
begin
  AssertEquals('a-b', RenderOf(
    '{% macro m(x, y) %}{{ x }}-{{ y }}{% endmacro %}{{ m(*''ab'') }}'));
end;

procedure TTestGingerRender.TestCallDynArgsOnUndefinedIsEmpty;
begin
  // *undefined_var unpacks to nothing (matches real Jinja's base
  // Undefined iterating as empty) rather than raising -- so every
  // macro param still falls back to its own default.
  AssertEquals('1-2', RenderOf(
    '{% macro m(a=1, b=2) %}{{ a }}-{{ b }}{% endmacro %}{{ m(*missing) }}'));
end;

procedure TTestGingerRender.TestCallDynArgsOnNonIterableRaises;
begin
  try
    RenderOf('{% macro m(a) %}{{ a }}{% endmacro %}{{ m(*5) }}');
    Fail('expected *5 (a non-iterable int) to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      AssertTrue('expected the error message to mention "iterable", got: ' + E.Message,
        Pos('iterable', E.Message) > 0);
  end;
end;

procedure TTestGingerRender.TestCallDynKwargsOnNonMappingRaises;
begin
  try
    RenderOf('{% macro m(a) %}{{ a }}{% endmacro %}{{ m(**5) }}');
    Fail('expected **5 (not a mapping) to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      AssertTrue('expected the error message to mention "mapping", got: ' + E.Message,
        Pos('mapping', E.Message) > 0);
  end;
end;

procedure TTestGingerRender.TestCallDynKwargsDuplicateKeyRaises;
var
  D: TGingerValue;
begin
  // Ground-truthed against real Jinja: f(1, c=5, **{'c':3}) raises
  // "got multiple values for keyword argument 'c'".
  D := GingerEmptyDict;
  D := GingerDictSet(D, 'c', GingerInt(3));
  Ctx.SetVar('kw', D);
  try
    RenderOf('{% macro m(a, b=0, c=0) %}{{ a }}{% endmacro %}{{ m(1, c=5, **kw) }}');
    Fail('expected a duplicate "c" keyword argument to raise');
  except
    on E: EAssertionFailedError do raise;
    on E: Exception do
      AssertTrue('expected the error message to mention "c", got: ' + E.Message,
        Pos('"c"', E.Message) > 0);
  end;
end;

procedure TTestGingerRender.TestFilterCallSiteDynArgsUnpacking;
begin
  // Ground-truthed: "hello world"|replace(*args) with args=['world',
  // 'there'] renders "hello there" -- *args/**kwargs apply uniformly
  // to filter calls, not just function/macro calls.
  Ctx.SetVar('args', GingerList([GingerStr('world'), GingerStr('there')]));
  AssertEquals('hello there', RenderOf('{{ "hello world"|replace(*args) }}'));
end;

procedure TTestGingerRender.TestTestCallSiteDynArgsUnpacking;
begin
  // Ground-truthed: 5 is divisibleby(*args) with args=[5] is True --
  // *args/**kwargs apply to "is" tests too.
  Ctx.SetVar('args', GingerList([GingerInt(5)]));
  AssertEquals('yes', RenderOf('{% if 5 is divisibleby(*args) %}yes{% else %}no{% endif %}'));
end;

procedure TTestGingerRender.TestWrapperMacroForwardsVarargsViaDynArgs;
begin
  // Ground-truthed against real Jinja: a wrapper macro with no declared
  // params forwards its own catch-all "varargs" into another call via
  // *varargs -- this only works if ArgsReferenceName (GingerAst.pas)
  // sees "varargs" inside DynArgs, which is what decides (ADR-0010) that
  // "outer" needs the catch-all bound at all.
  AssertEquals('1-2', RenderOf(
    '{% macro inner(a, b) %}{{ a }}-{{ b }}{% endmacro %}' +
    '{% macro outer() %}{{ inner(*varargs) }}{% endmacro %}' +
    '{{ outer(1, 2) }}'));
end;

procedure TTestGingerRender.TestWrapperMacroForwardsKwargsViaDynKwargs;
begin
  // Same shape as above but for **kwargs/DynKwargs.
  AssertEquals('1-2', RenderOf(
    '{% macro inner(a, b) %}{{ a }}-{{ b }}{% endmacro %}' +
    '{% macro outer() %}{{ inner(**kwargs) }}{% endmacro %}' +
    '{{ outer(a=1, b=2) }}'));
end;

procedure TTestGingerRender.TestPrintRendersSingleExpression;
begin
  Ctx.SetVar('a', GingerInt(42));
  AssertEquals('42', RenderOf('{% print a %}'));
end;

procedure TTestGingerRender.TestPrintMultipleCommaSeparatedExpressionsConcatenateNoSeparator;
begin
  // Ground-truthed: "{% print 1, 2 %}" -> '12', exactly like "{{ 1 }}{{ 2 }}".
  AssertEquals('12', RenderOf('{% print 1, 2 %}'));
end;

procedure TTestGingerRender.TestPrintTupleRendersAsTupleNotCommaConcatenation;
begin
  // Ground-truthed against real Jinja: parenthesizing turns the comma
  // into a single tuple literal instead of splitting "print"'s own
  // top-level argument list -- Ginger has no separate tuple repr (a
  // tuple is a gvList, same as "{{ (1, 2) }}" elsewhere), so this
  // renders as Ginger's own list repr, not upstream's "(1, 2)".
  AssertEquals('[1, 2]', RenderOf('{% print (1, 2) %}'));
end;

procedure TTestGingerRender.TestPrintBareRendersEmptyString;
begin
  AssertEquals('', RenderOf('{% print %}'));
end;

procedure TTestGingerRender.TestPrintAutoescapesLikePlainOutput;
begin
  Ctx.Autoescape := True;
  AssertEquals('&lt;b&gt;', RenderOf('{% print "<b>" %}'));
end;

const
  // Mirrors GingerGlobals.pas's private LOREM_IPSUM_WORDS verbatim
  // (jinja2.constants.LOREM_IPSUM_WORDS) -- used here only to check that
  // lipsum() draws its words from the real vocabulary, not to re-derive
  // the implementation.
  LipsumWordList =
    'a ac accumsan ad adipiscing aenean aliquam aliquet amet ante aptent ' +
    'arcu at auctor augue bibendum blandit class commodo condimentum congue ' +
    'consectetuer consequat conubia convallis cras cubilia cum curabitur ' +
    'curae cursus dapibus diam dictum dictumst dignissim dis dolor donec ' +
    'dui duis egestas eget eleifend elementum elit enim erat eros est et ' +
    'etiam eu euismod facilisi facilisis fames faucibus felis fermentum ' +
    'feugiat fringilla fusce gravida habitant habitasse hac hendrerit ' +
    'hymenaeos iaculis id imperdiet in inceptos integer interdum ipsum ' +
    'justo lacinia lacus laoreet lectus leo libero ligula litora lobortis ' +
    'lorem luctus maecenas magna magnis malesuada massa mattis mauris metus ' +
    'mi molestie mollis montes morbi mus nam nascetur natoque nec neque ' +
    'netus nibh nisi nisl non nonummy nostra nulla nullam nunc odio orci ' +
    'ornare parturient pede pellentesque penatibus per pharetra phasellus ' +
    'placerat platea porta porttitor posuere potenti praesent pretium ' +
    'primis proin pulvinar purus quam quis quisque rhoncus ridiculus risus ' +
    'rutrum sagittis sapien scelerisque sed sem semper senectus sit sociis ' +
    'sociosqu sodales sollicitudin suscipit suspendisse taciti tellus ' +
    'tempor tempus tincidunt torquent tortor tristique turpis ullamcorper ' +
    'ultrices ultricies urna ut varius vehicula vel velit venenatis ' +
    'vestibulum vitae vivamus viverra volutpat vulputate';

function LipsumWordIsKnown(const W: string): Boolean;
begin
  Result := Pos(' ' + LowerCase(W) + ' ', ' ' + LipsumWordList + ' ') > 0;
end;

procedure TTestGingerRender.TestLipsumParagraphCountAndWordCountPerParagraph;
var
  Paragraphs, Words: TTestStringArray;
begin
  Ctx.Autoescape := False;
  Paragraphs := SplitOnSubstring(RenderOf('{{ lipsum(3, false, 5, 6) }}'), #10#10);
  AssertEquals(3, Length(Paragraphs));
  Words := SplitOnWhitespace(StringReplace(StringReplace(Paragraphs[0], ',', '', [rfReplaceAll]),
    '.', '', [rfReplaceAll]));
  AssertEquals(5, Length(Words));
end;

procedure TTestGingerRender.TestLipsumEachParagraphCapitalizedAndEndsWithFullStop;
var
  Paragraphs: TTestStringArray;
  I: Integer;
begin
  Ctx.Autoescape := False;
  Paragraphs := SplitOnSubstring(RenderOf('{{ lipsum(4, false, 5, 10) }}'), #10#10);
  for I := 0 to High(Paragraphs) do
  begin
    AssertTrue('paragraph starts uppercase', Paragraphs[I][1] in ['A'..'Z']);
    AssertTrue('paragraph ends with a full stop',
      Paragraphs[I][Length(Paragraphs[I])] = '.');
  end;
end;

procedure TTestGingerRender.TestLipsumNoAdjacentRepeatedWords;
var
  Words: TTestStringArray;
  I: Integer;
  A, B: string;
begin
  Ctx.Autoescape := False;
  Words := SplitOnWhitespace(StringReplace(StringReplace(
    RenderOf('{{ lipsum(5, false, 15, 30) }}'), ',', '', [rfReplaceAll]),
    '.', '', [rfReplaceAll]));
  for I := 1 to High(Words) do
  begin
    A := LowerCase(Words[I - 1]);
    B := LowerCase(Words[I]);
    AssertTrue('no two adjacent words are the same word', A <> B);
  end;
end;

procedure TTestGingerRender.TestLipsumEveryWordIsFromTheWordList;
var
  Words: TTestStringArray;
  I: Integer;
begin
  Ctx.Autoescape := False;
  Words := SplitOnWhitespace(StringReplace(StringReplace(
    RenderOf('{{ lipsum(5, false, 15, 30) }}'), ',', '', [rfReplaceAll]),
    '.', '', [rfReplaceAll]));
  for I := 0 to High(Words) do
    AssertTrue('"' + Words[I] + '" is in the lorem ipsum word list',
      LipsumWordIsKnown(Words[I]));
end;

procedure TTestGingerRender.TestLipsumHtmlTrueWrapsParagraphsAndEscapes;
var
  Rendered: string;
begin
  Ctx.Autoescape := True;
  Rendered := RenderOf('{{ lipsum(2) }}');
  AssertTrue('starts with <p>', Copy(Rendered, 1, 3) = '<p>');
  AssertTrue('paragraphs separated by a single newline', Pos(#10'<p>', Rendered) > 0);
  AssertTrue('never HTML-escaped (markup is Safe)', Pos('&lt;', Rendered) = 0);
end;

procedure TTestGingerRender.TestLipsumHtmlFalseJoinsWithBlankLine;
var
  Rendered: string;
begin
  Ctx.Autoescape := False;
  Rendered := RenderOf('{{ lipsum(2, false) }}');
  AssertTrue('no <p> wrapping', Pos('<p>', Rendered) = 0);
  AssertTrue('paragraphs separated by a blank line', Pos(#10#10, Rendered) > 0);
end;

procedure TTestGingerRender.TestLipsumZeroCountRendersEmpty;
begin
  AssertEquals('', RenderOf('{{ lipsum(0) }}'));
end;

procedure TTestGingerRender.TestLipsumKeywordArgumentsWork;
var
  Paragraphs: TTestStringArray;
begin
  Ctx.Autoescape := False;
  Paragraphs := SplitOnSubstring(RenderOf('{{ lipsum(n=2, html=false, min=5, max=6) }}'), #10#10);
  AssertEquals(2, Length(Paragraphs));
end;

procedure TTestGingerRender.TestLipsumUnknownKeywordArgumentRaises;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    RenderOf('{{ lipsum(bogus=1) }}');
  except
    on E: EGingerEvalError do Raised := True;
  end;
  AssertTrue('expected EGingerEvalError on unknown keyword', Raised);
end;

procedure TTestGingerRender.TestLipsumTooManyPositionalArgumentsRaises;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    RenderOf('{{ lipsum(1, true, 5, 10, 999) }}');
  except
    on E: EGingerEvalError do Raised := True;
  end;
  AssertTrue('expected EGingerEvalError on too many positional args', Raised);
end;

initialization
  RegisterTest(TTestGingerRender);

end.
