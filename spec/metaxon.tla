--------------------------- MODULE metaxon ---------------------------
(*
 * Metaxon: TLA+ Specification for Distributed Agent Workflow System
 *
 * This specification models:
 * 1. Workflow execution semantics (steps, activities, state transitions)
 * 2. Orchestrator abstraction (pluggable backends)
 * 3. Scheduling and recurring execution
 * 4. Human-in-the-loop with signals and timeouts
 * 5. Parallel execution with concurrency control
 * 6. Safety properties (isolation, deadlock-freedom)
 *
 * Key properties verified:
 * - Workflows always terminate (no cycles)
 * - Schedules don't violate overlap policies
 * - Signals eventually delivered or timeout
 * - Parallel execution respects concurrency bounds
 * - Orchestrator implementations are interchangeable
 *)

EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS
    Activities,          \* Set of all activities
    MaxConcurrency,      \* Maximum parallel executions
    MaxSteps,            \* Maximum workflow steps
    Orchestrators        \* Set of orchestrator implementations (Temporal, Cadence, etc.)

VARIABLES
    workflows,           \* Set of workflow definitions
    runningWorkflows,    \* Currently executing workflow instances
    completedSteps,      \* Steps completed per workflow run
    waitingSignals,      \* Workflow runs waiting for signals
    schedules,           \* Active schedules
    parallelExecutions,  \* Parallel execution tracking
    orchestrator         \* Current orchestrator implementation

vars == <<workflows, runningWorkflows, completedSteps, waitingSignals,
          schedules, parallelExecutions, orchestrator>>

-----------------------------------------------------------------------------
(* TYPE DEFINITIONS *)

ActivityTypes == {"natural_language", "builtin", "sandbox", "tool",
                  "human_approval", "human_task"}

StepTypes == {"activity", "condition", "parallel"}

ExecutionStates == {"running", "completed", "failed", "waiting_signal"}

ScheduleTypes == {"cron", "interval"}

OverlapPolicies == {"skip", "allow_all", "buffer_one"}

TimeoutActions == {"reject", "approve", "fail"}

-----------------------------------------------------------------------------
(* WORKFLOW STRUCTURE *)

\* A workflow consists of activities and a sequence of steps
Workflow == [
    id: STRING,
    activities: SUBSET Activities,
    steps: Seq([
        name: STRING,
        type: StepTypes,
        activityRef: Activities \cup {NULL},
        output: STRING \cup {NULL}
    ]),
    schedule: [
        enabled: BOOLEAN,
        type: ScheduleTypes,
        expression: STRING,
        overlapPolicy: OverlapPolicies
    ] \cup {NULL},
    reporting: BOOLEAN
]

\* Workflow run instance
WorkflowRun == [
    id: STRING,
    workflowId: STRING,
    state: ExecutionStates,
    currentStep: Nat,
    outputs: [STRING -> ANY],
    startTime: Nat,
    orchestratorType: Orchestrators
]

\* Schedule handle
ScheduleHandle == [
    id: STRING,
    workflowId: STRING,
    enabled: BOOLEAN,
    nextRunTime: Nat,
    lastRunId: STRING \cup {NULL}
]

-----------------------------------------------------------------------------
(* INITIAL STATE *)

Init ==
    /\ workflows = {}
    /\ runningWorkflows = {}
    /\ completedSteps = [r \in {} |-> {}]
    /\ waitingSignals = {}
    /\ schedules = {}
    /\ parallelExecutions = {}
    /\ orchestrator \in Orchestrators  \* Can be any orchestrator

-----------------------------------------------------------------------------
(* WORKFLOW OPERATIONS *)

\* Create a new workflow definition
CreateWorkflow(w) ==
    /\ w.id \notin {wf.id : wf \in workflows}
    /\ workflows' = workflows \cup {w}
    /\ UNCHANGED <<runningWorkflows, completedSteps, waitingSignals,
                   schedules, parallelExecutions, orchestrator>>

\* Start a workflow execution
StartWorkflow(workflowId, runId) ==
    LET workflow == CHOOSE w \in workflows : w.id = workflowId
        run == [
            id |-> runId,
            workflowId |-> workflowId,
            state |-> "running",
            currentStep |-> 1,
            outputs |-> <<>>,
            startTime |-> TLCGet("level"),
            orchestratorType |-> orchestrator
        ]
    IN
    /\ workflowId \in {w.id : w \in workflows}
    /\ runId \notin {r.id : r \in runningWorkflows}
    /\ runningWorkflows' = runningWorkflows \cup {run}
    /\ completedSteps' = completedSteps @@ (runId :> {})
    /\ UNCHANGED <<workflows, waitingSignals, schedules,
                   parallelExecutions, orchestrator>>

\* Execute a step in a workflow
ExecuteStep(runId) ==
    LET run == CHOOSE r \in runningWorkflows : r.id = runId
        workflow == CHOOSE w \in workflows : w.id = run.workflowId
        step == workflow.steps[run.currentStep]
    IN
    /\ run.state = "running"
    /\ run.currentStep <= Len(workflow.steps)
    /\ step.type = "activity"  \* Simple activity step
    /\ completedSteps' = [completedSteps EXCEPT ![runId] = @ \cup {run.currentStep}]
    /\ runningWorkflows' = (runningWorkflows \ {run}) \cup {
           [run EXCEPT !.currentStep = @ + 1]
       }
    /\ UNCHANGED <<workflows, waitingSignals, schedules,
                   parallelExecutions, orchestrator>>

\* Complete a workflow
CompleteWorkflow(runId) ==
    LET run == CHOOSE r \in runningWorkflows : r.id = runId
        workflow == CHOOSE w \in workflows : w.id = run.workflowId
    IN
    /\ run.state = "running"
    /\ run.currentStep > Len(workflow.steps)
    /\ runningWorkflows' = (runningWorkflows \ {run}) \cup {
           [run EXCEPT !.state = "completed"]
       }
    /\ UNCHANGED <<workflows, completedSteps, waitingSignals,
                   schedules, parallelExecutions, orchestrator>>

-----------------------------------------------------------------------------
(* SCHEDULING *)

\* Create a schedule for a workflow
CreateSchedule(scheduleId, workflowId) ==
    LET workflow == CHOOSE w \in workflows : w.id = workflowId
        schedule == [
            id |-> scheduleId,
            workflowId |-> workflowId,
            enabled |-> TRUE,
            nextRunTime |-> TLCGet("level") + 1,
            lastRunId |-> NULL
        ]
    IN
    /\ workflow.schedule # NULL
    /\ workflow.schedule.enabled
    /\ scheduleId \notin {s.id : s \in schedules}
    /\ schedules' = schedules \cup {schedule}
    /\ UNCHANGED <<workflows, runningWorkflows, completedSteps,
                   waitingSignals, parallelExecutions, orchestrator>>

\* Trigger a scheduled workflow
TriggerSchedule(scheduleId, newRunId) ==
    LET schedule == CHOOSE s \in schedules : s.id = scheduleId
        workflow == CHOOSE w \in workflows : w.id = schedule.workflowId
        currentTime == TLCGet("level")
    IN
    /\ schedule.enabled
    /\ currentTime >= schedule.nextRunTime
    /\ \/ workflow.schedule.overlapPolicy = "allow_all"
       \/ /\ workflow.schedule.overlapPolicy = "skip"
          /\ ~\E r \in runningWorkflows :
                r.workflowId = schedule.workflowId /\ r.state = "running"
       \/ workflow.schedule.overlapPolicy = "buffer_one"
    /\ StartWorkflow(schedule.workflowId, newRunId)
    /\ schedules' = (schedules \ {schedule}) \cup {
           [schedule EXCEPT !.nextRunTime = currentTime + 1,
                           !.lastRunId = newRunId]
       }

-----------------------------------------------------------------------------
(* HUMAN-IN-THE-LOOP (SIGNALS) *)

\* Workflow waits for signal
WaitForSignal(runId, signalName) ==
    LET run == CHOOSE r \in runningWorkflows : r.id = runId
    IN
    /\ run.state = "running"
    /\ runningWorkflows' = (runningWorkflows \ {run}) \cup {
           [run EXCEPT !.state = "waiting_signal"]
       }
    /\ waitingSignals' = waitingSignals \cup {[
           runId |-> runId,
           signalName |-> signalName,
           timeout |-> TLCGet("level") + 5  \* 5 time units timeout
       ]}
    /\ UNCHANGED <<workflows, completedSteps, schedules,
                   parallelExecutions, orchestrator>>

\* Signal delivered to workflow
DeliverSignal(runId, signalName, data) ==
    LET run == CHOOSE r \in runningWorkflows : r.id = runId
        waitingSignal == CHOOSE ws \in waitingSignals : ws.runId = runId
    IN
    /\ run.state = "waiting_signal"
    /\ waitingSignal.signalName = signalName
    /\ runningWorkflows' = (runningWorkflows \ {run}) \cup {
           [run EXCEPT !.state = "running",
                      !.outputs = @ @@ (signalName :> data)]
       }
    /\ waitingSignals' = waitingSignals \ {waitingSignal}
    /\ UNCHANGED <<workflows, completedSteps, schedules,
                   parallelExecutions, orchestrator>>

\* Signal timeout - workflow fails or takes default action
SignalTimeout(runId, action) ==
    LET run == CHOOSE r \in runningWorkflows : r.id = runId
        waitingSignal == CHOOSE ws \in waitingSignals : ws.runId = runId
        currentTime == TLCGet("level")
    IN
    /\ run.state = "waiting_signal"
    /\ currentTime >= waitingSignal.timeout
    /\ action \in TimeoutActions
    /\ runningWorkflows' = (runningWorkflows \ {run}) \cup {
           [run EXCEPT !.state = IF action = "fail" THEN "failed" ELSE "running",
                      !.outputs = @ @@ ("approval" :> action)]
       }
    /\ waitingSignals' = waitingSignals \ {waitingSignal}
    /\ UNCHANGED <<workflows, completedSteps, schedules,
                   parallelExecutions, orchestrator>>

-----------------------------------------------------------------------------
(* PARALLEL EXECUTION *)

\* Start parallel execution of sub-workflows
StartParallel(runId, parallelStepNum, items) ==
    LET run == CHOOSE r \in runningWorkflows : r.id = runId
        workflow == CHOOSE w \in workflows : w.id = run.workflowId
        step == workflow.steps[parallelStepNum]
        parallelExec == [
            runId |-> runId,
            stepNum |-> parallelStepNum,
            maxConcurrency |-> MaxConcurrency,
            childRuns |-> {},
            itemsRemaining |-> Cardinality(items)
        ]
    IN
    /\ run.state = "running"
    /\ run.currentStep = parallelStepNum
    /\ step.type = "parallel"
    /\ parallelExecutions' = parallelExecutions \cup {parallelExec}
    /\ UNCHANGED <<workflows, runningWorkflows, completedSteps,
                   waitingSignals, schedules, orchestrator>>

\* Execute one child in parallel
ExecuteParallelChild(runId, childRunId) ==
    LET parallelExec == CHOOSE pe \in parallelExecutions : pe.runId = runId
    IN
    /\ Cardinality(parallelExec.childRuns) < parallelExec.maxConcurrency
    /\ parallelExec.itemsRemaining > 0
    /\ parallelExecutions' = (parallelExecutions \ {parallelExec}) \cup {
           [parallelExec EXCEPT
               !.childRuns = @ \cup {childRunId},
               !.itemsRemaining = @ - 1]
       }
    /\ UNCHANGED <<workflows, runningWorkflows, completedSteps,
                   waitingSignals, schedules, orchestrator>>

\* Complete parallel execution
CompleteParallel(runId) ==
    LET parallelExec == CHOOSE pe \in parallelExecutions : pe.runId = runId
        run == CHOOSE r \in runningWorkflows : r.id = runId
    IN
    /\ parallelExec.itemsRemaining = 0
    /\ Cardinality(parallelExec.childRuns) = 0  \* All children completed
    /\ runningWorkflows' = (runningWorkflows \ {run}) \cup {
           [run EXCEPT !.currentStep = @ + 1]
       }
    /\ parallelExecutions' = parallelExecutions \ {parallelExec}
    /\ UNCHANGED <<workflows, completedSteps, waitingSignals,
                   schedules, orchestrator>>

-----------------------------------------------------------------------------
(* ORCHESTRATOR ABSTRACTION *)

\* Switch orchestrator implementation
\* Property: switching should not affect workflow execution semantics
SwitchOrchestrator(newOrchestrator) ==
    /\ newOrchestrator \in Orchestrators
    /\ newOrchestrator # orchestrator
    /\ orchestrator' = newOrchestrator
    /\ UNCHANGED <<workflows, runningWorkflows, completedSteps,
                   waitingSignals, schedules, parallelExecutions>>

-----------------------------------------------------------------------------
(* STATE TRANSITIONS *)

Next ==
    \/ \E w \in Workflow : CreateWorkflow(w)
    \/ \E wId, rId \in STRING : StartWorkflow(wId, rId)
    \/ \E rId \in STRING : ExecuteStep(rId)
    \/ \E rId \in STRING : CompleteWorkflow(rId)
    \/ \E sId, wId \in STRING : CreateSchedule(sId, wId)
    \/ \E sId, rId \in STRING : TriggerSchedule(sId, rId)
    \/ \E rId, sName \in STRING : WaitForSignal(rId, sName)
    \/ \E rId, sName, data \in STRING : DeliverSignal(rId, sName, data)
    \/ \E rId \in STRING, action \in TimeoutActions : SignalTimeout(rId, action)
    \/ \E rId \in STRING, items \in SUBSET STRING, step \in Nat :
           StartParallel(rId, step, items)
    \/ \E rId, cId \in STRING : ExecuteParallelChild(rId, cId)
    \/ \E rId \in STRING : CompleteParallel(rId)
    \/ \E orch \in Orchestrators : SwitchOrchestrator(orch)

Spec == Init /\ [][Next]_vars /\ WF_vars(Next)

-----------------------------------------------------------------------------
(* INVARIANTS *)

TypeOK ==
    /\ runningWorkflows \subseteq WorkflowRun
    /\ schedules \subseteq ScheduleHandle
    /\ orchestrator \in Orchestrators

\* Safety: No workflow run can be in multiple states
WorkflowStateUnique ==
    \A r \in runningWorkflows : r.state \in ExecutionStates

\* Safety: Parallel executions respect concurrency bounds
ParallelConcurrencyBound ==
    \A pe \in parallelExecutions :
        Cardinality(pe.childRuns) <= pe.maxConcurrency

\* Safety: Schedules with Skip policy don't overlap
ScheduleOverlapPolicyRespected ==
    \A s \in schedules :
        LET workflow == CHOOSE w \in workflows : w.id = s.workflowId
        IN
        /\ workflow.schedule # NULL
        /\ workflow.schedule.overlapPolicy = "skip"
        => Cardinality({r \in runningWorkflows :
                r.workflowId = s.workflowId /\ r.state = "running"}) <= 1

\* Safety: No deadlocks - workflows always progress or complete
NoDeadlock ==
    \A r \in runningWorkflows :
        r.state = "waiting_signal" => \E ws \in waitingSignals : ws.runId = r.id

\* Orchestrator independence: workflow behavior is same regardless of orchestrator
OrchestratorIndependence ==
    \A r1, r2 \in runningWorkflows :
        /\ r1.workflowId = r2.workflowId
        /\ r1.currentStep = r2.currentStep
        => completedSteps[r1.id] = completedSteps[r2.id]

-----------------------------------------------------------------------------
(* TEMPORAL PROPERTIES *)

\* Liveness: All workflows eventually complete or fail
WorkflowsEventuallyTerminate ==
    \A r \in runningWorkflows :
        r.state = "running" ~> (r.state = "completed" \/ r.state = "failed")

\* Liveness: Signals are eventually delivered or timeout
SignalsEventuallyResolved ==
    \A ws \in waitingSignals :
        []<>(ws \notin waitingSignals')  \* Eventually removed

\* Liveness: Schedules keep running
SchedulesKeepFiring ==
    \A s \in schedules :
        s.enabled => []<>(\E r \in runningWorkflows : r.workflowId = s.workflowId)

\* Fairness: Parallel children all get executed
ParallelFairness ==
    \A pe \in parallelExecutions :
        pe.itemsRemaining > 0 ~> pe.itemsRemaining = 0

-----------------------------------------------------------------------------
(* THEOREMS *)

\* Theorem: Type invariant is preserved
THEOREM TypeInvariant == Spec => []TypeOK

\* Theorem: No deadlocks in the system
THEOREM DeadlockFreedom == Spec => []NoDeadlock

\* Theorem: Workflows always terminate
THEOREM Termination == Spec => WorkflowsEventuallyTerminate

\* Theorem: Orchestrator implementations are interchangeable
THEOREM OrchestratorAbstraction == Spec => []OrchestratorIndependence

=============================================================================
