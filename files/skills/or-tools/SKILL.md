---
name: or-tools
description: Solve optimization and constraint problems with Google OR-Tools - CP-SAT for scheduling, rostering, assignment, packing, and other combinatorial models; vehicle routing (VRP, TSP, time windows, capacities); linear and mixed-integer programs; network flows. Use when a task asks to schedule, allocate, assign, route, pack, or optimize under constraints, when brute force or a hand-written heuristic is being considered for such a problem, or when working on code that imports ortools.
---

# OR-Tools

Use the `ortools` Python wheel; never build OR-Tools from source for ordinary work.
`~/github/google-or-tools` is the fleet's source mirror of the fork's `stable` branch (the wheel's release line, 9.15 on 2026-12-19): read its docs and examples locally instead of guessing APIs.

## 0. Run it

In a project, add the dependency (`uv add ortools`).
For a one-off model, run without touching any environment:

```sh
uv run --no-project --with ortools python model.py
```

Check the wheel and the mirror agree when an API looks different from the docs:

```sh
uv run --no-project --with ortools python -c "import ortools; print(ortools.__version__)"
cat ~/github/google-or-tools/Version.txt
```

## 1. Pick the solver

| Problem | Use | Local reference |
|---|---|---|
| Discrete decisions with logical, scheduling, or integer constraints (shifts, job shop, assignment, bin packing, sudoku-like) | CP-SAT, `ortools.sat.python.cp_model` | `ortools/sat/docs/` (model, scheduling, boolean_logic, integer_arithmetic, solver, troubleshooting) |
| Vehicle routing, TSP, pickup and delivery, time windows, capacities | Routing, `ortools.constraint_solver.pywrapcp` with `routing_enums_pb2` | `ortools/constraint_solver/samples/` (`vrp_*.py`, `tsp_*.py`, `cvrp*.py`) |
| Continuous or mixed-integer linear models | MathOpt (`ortools.math_opt.python`), or `pywraplp` in older code | `ortools/math_opt/samples/`, `ortools/linear_solver/samples/` |
| Max flow, min cost flow, shortest paths, assignment on a bipartite graph | Graph, `ortools.graph.python` | `ortools/graph/samples/` |

Prefer CP-SAT for any integer model, including linear ones with integer variables: it is usually the strongest solver in the package.
Find a runnable starting point with `ls ~/github/google-or-tools/examples/python` or `rg -l '<api name>' ~/github/google-or-tools/ortools/*/samples`.

## 2. Model well

- CP-SAT works on integers: scale fractional data to integers (cents, minutes) and say what scale you used.
- Give every variable the tightest domain you can justify; loose bounds slow the search.
- Use the specialised constraints (`add_no_overlap`, `add_cumulative`, `add_all_different`, `add_element`, interval variables) instead of encoding them with big-M linear constraints.
- Set a time limit (`solver.parameters.max_time_in_seconds`) and workers (`num_workers`) on anything that may run long.
- Report the status honestly: `OPTIMAL` is proven, `FEASIBLE` is a solution without a proof of optimality (give the objective and the best bound), and `INFEASIBLE` means the constraints contradict each other, so find which with `solver.sufficient_assumptions_for_infeasibility()` or by relaxing constraints, rather than returning an empty answer.
- Verify a solution against the original constraints in plain Python before presenting it; a modelling slip can produce an "optimal" answer to the wrong problem.

## 3. Never

- Never `pip install` into the system Python or the fleet clone, and never run `make`, `cmake`, or `bazel` in `~/github/google-or-tools`: a build there dirties the mirror and stops its daily fast-forward sync.
