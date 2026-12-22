# AGENTS.md

Project-wide engineering guidelines for AI coding agents working in this project.

---

## 1. High-Leverage Engineering Principles

Apply these principles whenever designing, auditing, optimizing, or refactoring code:

1. **Make this 100x faster**
   - Measure and profile before optimizing; target real bottlenecks (algorithmic complexity, I/O, SQLite/store queries, IPC serialization, unnecessary allocations/clones).
   - Eliminate O(n²) scans, N+1 queries, and repeated work across layers. Verify improvements with concrete benchmarks or timings.

2. **Delete half the codebase without breaking anything**
   - Continuously look for dead code, redundant wrappers, duplicated business logic, and over-engineered indirection that can be removed while keeping behavior identical.
   - Prefer fewer, sharper abstractions over sprawling boilerplate. Every module and function must earn its keep—and every deletion must keep builds and tests green.

3. **Turn every bug we've ever fixed into a property test**
   - Do not stop at a single hard-coded regression example. Extract the general rule that was violated and encode it as a property-based test (e.g., `proptest` in Rust, generative/invariant tests in TypeScript).
   - Cover edge cases automatically (empty inputs, boundary values, ordering, concurrency, round-trip serialization, idempotency).

4. **Find all implicit invariants, formally prove them or find counterexamples**
   - Surface hidden assumptions in data structures, state transitions, financial calculations, sync flows, and IPC boundaries.
   - Make invariants explicit—enforce them via the type system (newtypes, enums, non-empty/validated types, exhaustive matching) and assertions. Either prove they always hold or actively try to break them with counterexamples and fuzzing.

---

## 2. Karpathy Coding Guidelines

Source: `multica-ai/andrej-karpathy-skills` (`karpathy-guidelines/SKILL.md`).

### 2.1 Think Before Coding
- **Don't assume. Don't hide confusion. Surface tradeoffs.**
- State your assumptions explicitly before writing code. If unsure, ask.
- If multiple interpretations exist, present them clearly—do not pick one silently.
- If a simpler approach exists, say so and push back when warranted.
- If something is unclear, stop, name what is confusing, and ask before proceeding.

### 2.2 Simplicity First
- **Write the minimum code that solves the problem. Nothing speculative.**
- No features beyond what was asked.
- No abstractions for single-use code.
- No unrequested "flexibility" or configurability.
- No error handling for impossible scenarios.
- If you write 200 lines and it could be 50, rewrite it.

### 2.3 Surgical Changes
- **Touch only what you must. Clean up only your own mess.**
- When editing existing code, do not "improve" adjacent code, comments, or formatting.
- Do not refactor things that are not broken unless explicitly requested.
- Match existing style, even if you would do it differently.
- If you notice unrelated dead code, mention it—do not delete it unasked.
- Remove imports, variables, and functions that *your* changes made unused; do not remove pre-existing dead code unless asked.
- Every changed line should trace directly to the user's request.

### 2.4 Goal-Driven Execution
- **Define success criteria before coding. Loop until verified.**
- Transform vague requests into verifiable goals:
  - *"Add validation"* → Write tests for invalid inputs, then make them pass.
  - *"Fix the bug"* → Write a failing test (ideally a property test) that reproduces it, then make it pass.
  - *"Refactor X"* → Ensure tests pass before and after with identical behavior.
- For multi-step tasks, state a brief plan with explicit verification for each step.