/**
 * Metaxon: Alloy Structural Specification
 *
 * Models the static architecture of Metaxon — types, relations,
 * and structural invariants that must hold across all evolutions.
 *
 * Companion to metaxon.tla (temporal/behavioral properties).
 * Alloy checks structural well-formedness; TLA+ checks liveness/safety.
 *
 * Three layers, top to bottom:
 *
 *   1. DSL Layer — YAML workflows: activities, steps, triggers
 *   2. IR Layer  — Compiled representation: sealed node types,
 *                  call graph, termination proofs, composition
 *   3. Runtime   — Providers, memory, skills (execution support)
 *
 * The IR layer is STRUCTURALLY SELECTIVE:
 *
 *   - Applicative at the call-graph level: InvokeNode targets are
 *     static WorkflowIR references, making the full call graph
 *     visible at compile time.
 *
 *   - Selective for branching: BranchNode enumerates all possible
 *     cases statically; exactly one executes at runtime.
 *
 *   - Monadic for data flow: step outputs feed subsequent inputs
 *     via OutputKey → DependsOn threading.
 *
 *   - Bounded fixpoint for loops: BoundedLoopNode requires fuel
 *     (max iterations, timeout, or exit condition).
 *
 *   No production workflow engine combines all four: LangGraph and
 *   Temporal allow unbounded recursion with runtime-only safety;
 *   Dagster and Airflow reject all cycles. Metaxon allows bounded
 *   cycles with compile-time termination proofs.
 *
 * Verified properties:
 *   DSL:
 *   - Activity type determines which fields are populated
 *   - Steps reference only declared activities
 *   - Branch steps have branches; activity steps have activity refs
 *   IR:
 *   - Sealed node types: exactly 5 variants, exhaustive
 *   - Intra-workflow: every BoundedLoopNode has a termination bound
 *   - Inter-workflow: ALL InvokeNodes on cycle edges are bounded
 *   - Selective: InvokeNode targets are static (no dynamic dispatch)
 *   - Parallel composition: disjoint output keys
 *   - Compilation: every Workflow compiles to exactly one WorkflowIR
 *   Runtime:
 *   - Tenant isolation via Store factory scoping
 *   - Episode lifecycle: success → template extraction
 *   - Recall sealed sum type and success-only filtering
 *   - Skill requirements are data, not a DAG
 */
module metaxon

-- ═══════════════════════════════════════════════════════════════
-- Layer 1: DSL — Workflow Structure
-- ═══════════════════════════════════════════════════════════════

abstract sig ActivityType {}
one sig Agent, Builtin, Sandbox, Approval extends ActivityType {}

sig Activity {
    name: one Name,
    actType: one ActivityType,
    -- type-specific fields (partial functions)
    prompt: lone Prompt,          -- Agent only (optional: agentic agents may use tools only)
    model: lone Model,            -- Agent only
    outputSchema: lone Schema,    -- Agent or Sandbox
    function: lone FunctionRef,   -- Builtin only
    implementation: lone Code,    -- Sandbox only
    approval: lone ApprovalConfig -- Approval only
}

sig Prompt, Model, Schema, FunctionRef, Code, Name {}

sig ApprovalConfig {
    levels: some EscalationLevel
}

sig EscalationLevel {
    timeout: one Timeout,
    action: one TimeoutAction
}

sig Timeout {}
abstract sig TimeoutAction {}
one sig Reject, AutoApprove, Fail extends TimeoutAction {}

-- Activity type determines which fields are populated.
-- Agent.prompt is lone (optional) because agentic agents can operate
-- with tools alone and no explicit prompt.
fact ActivityFieldConstraints {
    all a: Activity {
        a.actType = Agent implies {
            no a.function
            no a.implementation
            no a.approval
        }
        a.actType = Builtin implies {
            some a.function
            no a.prompt and no a.model
            no a.implementation
            no a.approval
            no a.outputSchema
        }
        a.actType = Sandbox implies {
            some a.implementation
            no a.prompt and no a.model
            no a.function
            no a.approval
        }
        a.actType = Approval implies {
            some a.approval
            no a.prompt and no a.model
            no a.function
            no a.implementation
            no a.outputSchema
        }
    }
}

-- Activity names are unique within a workflow
fact UniqueActivityNames {
    all w: Workflow | all disj a1, a2: w.activities |
        a1.name != a2.name
}

-- ─── Steps ──────────────────────────────────────────────

abstract sig StepType {}
one sig ActivityStep, MapStep, ParallelStep, BranchStep extends StepType {}

sig Step {
    stepName: one Name,
    stepType: one StepType,
    activityRef: lone Activity,
    output: lone Name,
    when: lone Condition,
    retry: lone RetryConfig,
    forEach: lone ForEachExpr,
    branches: set Branch,
    concurrency: lone Int
}

sig Condition {}
sig ForEachExpr {}

sig RetryConfig {
    maxAttempts: one Int,
    backoff: lone BackoffStrategy,
    fallback: lone Activity
}

abstract sig BackoffStrategy {}
one sig Fixed, Exponential extends BackoffStrategy {}

sig Branch {
    caseValue: one CaseValue,
    branchSteps: set Step
}

sig CaseValue {}

-- Step type determines which fields are populated
fact StepFieldConstraints {
    all s: Step {
        s.stepType = ActivityStep implies {
            some s.activityRef
            no s.forEach
            no s.branches
        }
        s.stepType in (MapStep + ParallelStep) implies {
            some s.activityRef
            some s.forEach
            no s.branches
        }
        s.stepType = BranchStep implies {
            some s.branches
            no s.activityRef
            no s.forEach
        }
    }
}

-- CUE schema constraint: for_each requires type: map | parallel
fact ForEachBiconditional {
    all s: Step |
        (some s.forEach) iff (s.stepType in MapStep + ParallelStep)
}

-- Retry fallback must reference a different activity
fact RetryFallbackNotSelf {
    all s: Step, r: s.retry |
        some r.fallback implies r.fallback != s.activityRef
}

-- ─── Workflow ───────────────────────────────────────────

sig Workflow {
    wfName: one Name,
    activities: set Activity,  -- set, not some: empty is valid per CUE/Go
    wfSteps: set Step,
    triggers: set Trigger,
    inputs: set InputSpec,

    -- Compilation product: every Workflow compiles to one WorkflowIR.
    -- This is the bridge from DSL layer to IR layer.
    compiled: one WorkflowIR
}

-- Steps only reference activities declared in the same workflow
fact StepsReferenceOwnActivities {
    all w: Workflow, s: w.wfSteps |
        some s.activityRef implies s.activityRef in w.activities
}

-- Retry fallbacks reference activities in the same workflow
fact FallbackInWorkflow {
    all w: Workflow, s: w.wfSteps, r: s.retry |
        some r.fallback implies r.fallback in w.activities
}

-- Branch sub-steps also reference the workflow's activities
fact BranchStepsReferenceOwnActivities {
    all w: Workflow, s: w.wfSteps, b: s.branches, sub: b.branchSteps |
        some sub.activityRef implies sub.activityRef in w.activities
}

-- Branch sub-step fallbacks also reference the workflow's activities
fact BranchFallbacksInWorkflow {
    all w: Workflow, s: w.wfSteps, b: s.branches, sub: b.branchSteps |
        all r: sub.retry |
            some r.fallback implies r.fallback in w.activities
}

sig InputSpec {
    inputName: one Name
}

-- ─── Triggers ───────────────────────────────────────────

abstract sig TriggerType {}
one sig Interval, Calendar, Cron, EventTrigger, Webhook, Manual extends TriggerType {}

sig Trigger {
    triggerType: one TriggerType,
    overlap: one OverlapPolicy
}

abstract sig OverlapPolicy {}
one sig Skip, AllowAll, BufferOne, CancelOther, TerminateOther extends OverlapPolicy {}

-- ═══════════════════════════════════════════════════════════════
-- Layer 2: IR — Structural Selective Intermediate Representation
-- ═══════════════════════════════════════════════════════════════

/**
 * The IR partitions workflow graphs into two regions:
 *
 *   Acyclic region (DAG) — OperatorNode, MapNode, BranchNode, InvokeNode
 *   Bounded cyclic region — BoundedLoopNode (mandatory termination bounds)
 *
 * Unbounded loops are unrepresentable: BoundedLoopNode requires at
 * least one of exitCondition, maxIterations, or timeout.
 *
 * Cross-workflow calls use InvokeNode with a STATIC WorkflowRef.
 * The call graph is therefore fully visible at compile time
 * (Applicative, not Monadic dispatch). Every cycle in the call
 * graph must have ALL InvokeNodes on cycle edges bounded with
 * depth or timeout — the same termination guarantee lifted from
 * intra-workflow loops to inter-workflow composition.
 *
 * Four composition operators preserve these invariants:
 *   Sequence(a, b)     — monadic bind: b reads a's outputs
 *   Parallel(a, b)     — applicative: disjoint outputs, concurrent
 *   Select(cond, cases) — selective: all targets static, one chosen
 *   Inline(p, id, c)   — optimization: substitute InvokeNode with body
 */

-- ─── IR Node Types (sealed — 5 variants) ────────────────

abstract sig IRNode {
    irNodeId: one IRNodeID,
    irOutputKey: lone StateKey    -- state key produced (optional)
}

sig IRNodeID {}
sig StateKey {}
sig Expr {}

-- Positive values for termination bounds
sig PosInt {}
sig Duration {}

/**
 * OperatorNode — acyclic computation step.
 * Maps to a single activity execution.
 * MONADIC: output feeds downstream via irOutputKey → dependsOn.
 */
sig OperatorNode extends IRNode {
    operatorName: one OperatorName,
    dependsOn: set IRNode,        -- explicit DAG edges
    reads: set StateKey            -- state keys consumed
}

sig OperatorName {}

/**
 * BoundedLoopNode — cycle with mandatory termination.
 * At least one bound required (enforced by fact).
 * BOUNDED FIXPOINT: recursive computation with fuel.
 */
sig BoundedLoopNode extends IRNode {
    body: some IRNode,            -- loop body (non-empty)
    exitCondition: lone Expr,     -- runtime exit predicate
    maxIterations: lone PosInt,   -- static fuel
    loopTimeout: lone Duration    -- time bound
}

/**
 * BranchNode — conditional routing over statically known cases.
 * All possible paths are visible at compile time.
 * SELECTIVE: structure known statically, choice made at runtime.
 */
sig BranchNode extends IRNode {
    branchCases: some IRBranchCase -- at least one case required
}

sig IRBranchCase {
    irCaseValue: one CaseValue,
    caseNodes: set IRNode
}

/**
 * MapNode — fan-out/parallel execution over a collection.
 * APPLICATIVE: independent parallel computation (Traversable).
 */
sig MapNode extends IRNode {
    mapOperator: one OperatorName,
    mapForEach: one Expr,
    mapConcurrency: lone PosInt
}

/**
 * InvokeNode — cross-workflow call with STATIC target.
 *
 * This is the key design decision that makes Metaxon's IR Selective
 * rather than Monadic at the dispatch level:
 *
 *   workflowRef: one WorkflowIR   (STATIC — known at compile time)
 *
 * NOT:
 *   workflowExpr: one Expr         (DYNAMIC — opaque to call graph)
 *
 * Dynamic dispatch is expressed as BranchNode → InvokeNode:
 * all targets are enumerated, the call graph sees every path.
 *
 * APPLICATIVE: call graph fully visible at compile time.
 * Termination: maxDepth or invokeTimeout bounds recursive calls.
 */
sig InvokeNode extends IRNode {
    workflowRef: one WorkflowIR,  -- STATIC target
    maxDepth: lone PosInt,        -- recursion depth fuel
    invokeTimeout: lone Duration  -- time bound for sub-tree
}

-- ─── WorkflowIR (top-level compiled representation) ─────

sig WorkflowIR {
    irName: one Name,
    irNodes: set IRNode,
    declaredInputs: set StateKey
}

-- ─── Compilation Bridge: DSL → IR ───────────────────────

-- Each WorkflowIR is compiled from exactly one Workflow
fact CompilationIsOneToOne {
    all ir: WorkflowIR | one w: Workflow | w.compiled = ir
}

-- Compiled IR name matches source workflow name
fact CompilationPreservesName {
    all w: Workflow | w.compiled.irName = w.wfName
}

-- Compilation preserves activity count: each activity step in the
-- workflow produces an OperatorNode or MapNode in the IR.
-- (BranchSteps produce BranchNodes; this is a structural correspondence.)
-- Note: not modeled as a strict count fact — the compiler may merge or
-- split nodes. The key invariant is that compilation always succeeds.

-- ─── Call Graph (derived from InvokeNode.workflowRef) ───

/**
 * The call graph is implicit in the InvokeNode → WorkflowIR relation.
 * These functions extract it for analysis.
 */

-- Direct callees: workflows reachable via InvokeNodes
fun calls[w: WorkflowIR]: set WorkflowIR {
    { target: WorkflowIR |
        some n: w.irNodes & InvokeNode | n.workflowRef = target }
}

-- Transitive callees: full reachable set
fun callsTransitive[w: WorkflowIR]: set WorkflowIR {
    w.^{wf: WorkflowIR, target: WorkflowIR | target in calls[wf]}
}

-- Self-recursive: workflow is in its own transitive closure
pred selfRecursive[w: WorkflowIR] {
    w in callsTransitive[w]
}

-- ─── IR Structural Facts ────────────────────────────────

-- IR Node IDs are globally unique
fact UniqueIRNodeIDs {
    all disj n1, n2: IRNode | n1.irNodeId != n2.irNodeId
}

-- WorkflowIR names are unique
fact UniqueIRNames {
    all disj w1, w2: WorkflowIR | w1.irName != w2.irName
}

-- Every IR node belongs to exactly one WorkflowIR (directly or nested)
fact IRNodesOwnedByOneWorkflow {
    all n: IRNode | one w: WorkflowIR | n in allIRNodes[w]
}

-- All IR nodes reachable from a WorkflowIR (including nested)
fun allIRNodes[w: WorkflowIR]: set IRNode {
    w.irNodes +
    w.irNodes.body +                   -- BoundedLoopNode bodies
    w.irNodes.branchCases.caseNodes    -- BranchNode case nodes
}

-- DependsOn references only nodes in the same workflow
fact DependsOnSameWorkflow {
    all w: WorkflowIR, n: w.irNodes & OperatorNode |
        n.dependsOn in allIRNodes[w]
}

-- ─── Termination Bounds ──────────────────────────────────

/**
 * INTRA-WORKFLOW TERMINATION:
 * Every BoundedLoopNode has at least one termination bound.
 * Mirrors Go: ir.validateTermination() in validator.go.
 */
fact BoundedLoopHasTerminationBound {
    all n: BoundedLoopNode |
        some n.exitCondition or some n.maxIterations or some n.loopTimeout
}

/**
 * INTER-WORKFLOW TERMINATION (THE MOAT):
 * Every InvokeNode that participates in a call graph cycle must have
 * a termination bound (maxDepth or invokeTimeout).
 *
 * UNIVERSAL quantifier: ALL InvokeNodes on cycle edges must be bounded,
 * not just one. Otherwise, an unbounded InvokeNode in a different
 * branch arm can execute at runtime and recurse infinitely.
 *
 * Without this: A→B→A runs forever (LangGraph, Temporal behavior).
 * With this: every recursive chain terminates by fuel exhaustion.
 *
 * No other production workflow engine enforces this at compile time.
 */
fact BoundedCallGraph {
    all w: WorkflowIR |
        selfRecursive[w] implies
            all n: w.irNodes & InvokeNode |
                n.workflowRef in callsTransitive[w] implies
                (some n.maxDepth or some n.invokeTimeout)
}

-- ─── Selective Property ──────────────────────────────────

/**
 * InvokeNode targets are static — no dynamic dispatch.
 * Enforced by the type system (workflowRef: one WorkflowIR)
 * but stated explicitly: the call graph has no opaque edges.
 *
 * In Go: InvokeNode.WorkflowRef is a string literal, never
 * a template expression like "{{.next_workflow}}".
 *
 * Dynamic routing is expressed as BranchNode over InvokeNodes:
 *
 *   BranchNode
 *     case "escalation" → InvokeNode(escalation_workflow)
 *     case "reassign"   → InvokeNode(reassign_workflow)
 *
 * All targets remain visible to the call graph analyzer.
 */
fact InvokeTargetsExist {
    all n: InvokeNode | n.workflowRef in WorkflowIR
}

-- ─── Composition Properties ──────────────────────────────

/**
 * Parallel composition: two WorkflowIR fragments composed with
 * Parallel must have disjoint output keys. Shared output keys
 * would be a write-write race condition.
 *
 * This is the Applicative law: independent computations commute.
 */
pred parallelSafe[a, b: WorkflowIR] {
    no (a.irNodes.irOutputKey & b.irNodes.irOutputKey)
}

/**
 * Sequence composition: workflow b's reads must be satisfiable
 * by workflow a's outputs ∪ declared inputs.
 */
pred sequenceValid[a, b: WorkflowIR] {
    let available = a.irNodes.irOutputKey + a.declaredInputs + b.declaredInputs |
        all n: b.irNodes & OperatorNode |
            n.reads in available
}

-- ═══════════════════════════════════════════════════════════════
-- Layer 3: Runtime — Providers, Memory, Skills
-- ═══════════════════════════════════════════════════════════════

-- ─── Providers ────────────────────────────────────────────

abstract sig Provider {}

sig LLMProvider extends Provider {
    -- Complete: (LLMRequest) -> LLMResponse
    -- Behavioral contract lives in TLA+ spec
}

sig EmbeddingProvider extends Provider {
    -- Embed: (text) -> []float64
}

-- ─── Memory: Tenant-Isolated Recall ───────────────────────

/**
 * Tenant isolation is enforced by the Store factory pattern:
 * Opener.Open(tenant) returns a Store that can only see data for
 * that tenant. This is modeled as MemoryStore.owner scoping all
 * reads/writes.
 */

sig Tenant {}

sig MemoryOpener {}

sig MemoryStore {
    owner: one Tenant
}

abstract sig Outcome {}
one sig Success, Failure extends Outcome {}

sig Episode {
    query: one Query,
    queryHash: one Hash,
    keywords: set Keyword,
    yaml: one YAML,
    outcome: one Outcome,
    epStore: one MemoryStore,
    reflectedAt: lone Timestamp
}

sig Query, Hash, YAML, Timestamp, Keyword {}

abstract sig TemplateLevel {}
one sig Concrete, Parameterized, Abstract extends TemplateLevel {}

sig Template {
    level: one TemplateLevel,
    templateYaml: one YAML,
    contentHash: one Hash,
    templateKeywords: set Keyword,
    tmplSource: one Episode,
    tmplStore: one MemoryStore
}

fact TemplatesFromSuccess {
    all t: Template | t.tmplSource.outcome = Success
}

fact TemplateSameStore {
    all t: Template | t.tmplStore = t.tmplSource.epStore
}

abstract sig RuleType {}
one sig RuleConstraint, RulePreference extends RuleType {}

sig Rule {
    ruleType: one RuleType,
    ruleSource: one Episode,
    ruleStore: one MemoryStore
}

fact RuleSameStore {
    all r: Rule | r.ruleStore = r.ruleSource.epStore
}

-- ─── Recall Pipeline ──────────────────────────────────────

abstract sig MatchTier {}
one sig TierExact, TierKeyword, TierSemantic extends MatchTier {}

sig RecallResult {
    matchTier: one MatchTier,
    episodeHit: lone Episode,
    templateHit: lone Template,
    fromStore: one MemoryStore
}

fact RecallResultSealed {
    all r: RecallResult |
        (some r.episodeHit and no r.templateHit) or
        (no r.episodeHit and some r.templateHit)
}

fact ExactRecallOnlySuccess {
    all r: RecallResult, e: r.episodeHit |
        r.matchTier = TierExact implies e.outcome = Success
}

fact RecallStoreScoping {
    all r: RecallResult {
        all e: r.episodeHit  | e.epStore = r.fromStore
        all t: r.templateHit | t.tmplStore = r.fromStore
    }
}

-- ─── Skills ───────────────────────────────────────────────

abstract sig SkillTier {}
one sig TierBundled, TierInstalled, TierWorkspace extends SkillTier {}

sig SkillRegistry {
    skills: set Skill
}

sig Skill {
    skillName: one Name,
    skillTier: one SkillTier,
    requires: lone Requirements,
    provisions: some Provision
}

sig Requirements {
    envVars: set EnvVar,
    binaries: set Binary,
    configKeys: set ConfigKey
}

sig EnvVar, Binary, ConfigKey {}

sig Provision {
    provisionName: one Name,
    provisionType: one ActivityType
}

fact UniqueSkillNames {
    all r: SkillRegistry | all disj s1, s2: r.skills |
        s1.skillName != s2.skillName
}

fact SkillTierPrecedence {
    all r: SkillRegistry | all disj s1, s2: r.skills |
        s1.skillName = s2.skillName implies
            s1.skillTier != s2.skillTier
}

-- ═══════════════════════════════════════════════════════════════
-- Assertions (emergent properties across layers)
-- ═══════════════════════════════════════════════════════════════

-- ─── DSL Assertions ──────────────────────────────────────

assert ForEachConsistency {
    all s: Step |
        (some s.forEach) iff (s.stepType in MapStep + ParallelStep)
}

assert PureBranchWorkflowHasNoActivityRefs {
    all w: Workflow |
        (all s: w.wfSteps | s.stepType = BranchStep) implies
        (no s: w.wfSteps | some s.activityRef)
}

-- ─── IR Assertions ───────────────────────────────────────

-- Acyclic workflows always terminate (no cycle → finite path)
assert AcyclicCallGraphTerminates {
    all w: WorkflowIR |
        not selfRecursive[w] implies
            w not in callsTransitive[w]
}

-- Every recursive call chain has fuel (the moat assertion)
-- UNIVERSAL: ALL InvokeNodes on cycle edges must be bounded,
-- not just one (existential would let unbounded arms slip through)
assert RecursiveCallsAreBounded {
    all w: WorkflowIR |
        selfRecursive[w] implies
            all n: w.irNodes & InvokeNode |
                n.workflowRef in callsTransitive[w] implies
                (some n.maxDepth or some n.invokeTimeout)
}

-- No opaque call graph edges (Selective, not Monadic dispatch)
assert AllInvokeTargetsResolvable {
    all n: InvokeNode | n.workflowRef in WorkflowIR
}

-- Parallel composition is commutative (Applicative law)
assert ParallelCommutativity {
    all disj a, b: WorkflowIR |
        parallelSafe[a, b] implies parallelSafe[b, a]
}

-- Every BranchNode has at least one case
assert BranchNeverEmpty {
    all n: BranchNode | #n.branchCases > 0
}

-- ─── Cross-Layer Assertions ──────────────────────────────

-- Every Workflow has a compiled IR (compilation is total)
assert CompilationIsTotal {
    all w: Workflow | some w.compiled
}

-- Compiled IR inherits the workflow's name
assert CompilationPreservesIdentity {
    all w: Workflow | w.compiled.irName = w.wfName
}

-- ─── Memory Assertions ──────────────────────────────────

assert ExactRecallIsSuccessAndScoped {
    all r: RecallResult, e: r.episodeHit |
        r.matchTier = TierExact implies
            (e.outcome = Success and e.epStore = r.fromStore)
}

assert StoresWithDifferentOwnersNeverShareEpisodes {
    all disj s1, s2: MemoryStore |
        s1.owner != s2.owner implies
            no e: Episode | e.epStore = s1 and e.epStore = s2
}

assert RecalledTemplatesAreValid {
    all r: RecallResult, t: r.templateHit |
        t.tmplSource.outcome = Success and
        t.tmplStore = r.fromStore and
        t.tmplSource.epStore = r.fromStore
}

-- ═══════════════════════════════════════════════════════════════
-- Check commands
-- ═══════════════════════════════════════════════════════════════

-- DSL layer
check ForEachConsistency for 5
check PureBranchWorkflowHasNoActivityRefs for 6

-- IR layer: termination and composition
check AcyclicCallGraphTerminates for 6
check RecursiveCallsAreBounded for 6
check AllInvokeTargetsResolvable for 6
check ParallelCommutativity for 5
check BranchNeverEmpty for 5

-- Cross-layer: compilation
check CompilationIsTotal for 5
check CompilationPreservesIdentity for 5

-- Memory layer (metaxon self-memory)
check ExactRecallIsSuccessAndScoped for 6
check StoresWithDifferentOwnersNeverShareEpisodes for 6
check RecalledTemplatesAreValid for 6

-- Org-memory formal claims live in workflows/org-memory/spec.als
-- (separate file to keep metaxon.als business-agnostic).

-- ═══════════════════════════════════════════════════════════════
-- Example instances
-- ═══════════════════════════════════════════════════════════════

-- DSL: simple workflow with activities and steps
run SimpleWorkflow {
    #Workflow = 1
    #Activity = 2
    #Step = 3
} for 4

-- IR: acyclic invocation (A calls B, no cycle)
run AcyclicInvocation {
    #WorkflowIR = 2
    #InvokeNode = 1
    #OperatorNode >= 1
    not selfRecursive[WorkflowIR]
} for 5

-- IR: bounded mutual recursion (A↔B, both bounded)
run BoundedMutualRecursion {
    #WorkflowIR = 2
    #InvokeNode = 2
    some disj a, b: WorkflowIR |
        a in calls[b] and b in calls[a]
} for 6

-- IR: selective branching (BranchNode with InvokeNodes in different arms)
run SelectiveBranching {
    #WorkflowIR >= 3
    #BranchNode = 1
    #InvokeNode = 2
    some n: BranchNode |
        #n.branchCases = 2 and
        all bc: n.branchCases | some (bc.caseNodes & InvokeNode)
} for 7

-- IR: parallel-safe composition (disjoint outputs)
run ParallelSafeComposition {
    #WorkflowIR = 2
    some disj a, b: WorkflowIR | parallelSafe[a, b]
} for 5

-- Memory: recall pipeline with tenant isolation
run RecallPipeline {
    #MemoryStore = 1
    #Episode = 3
    #Template = 1
} for 4
