# Contract: <block>

Status: draft | approved (by <Blake/Calvin>, YYYY-MM-DD). After approval, a change needs a decision record.
Machine-readable copy: `<block>.yaml` (same interface and REQ ids; the runner reads it).
Sources: docs/plan/plan-revA.md §<section>, docs/architecture.md §<section>.

## Interface
| Port | Dir | Width | Description |
|---|---|---|---|
| clk | in | 1 | TT clock (50 MHz default) |
| rst_n | in | 1 | Async-assert, sync-release reset, active low |
| <port> | in/out | <n> | <what it carries, units> |

- Clock/reset: <reset values of every output; behaviour while in reset>
- Latency: <cycles from input to output, and what "valid" means>
- Register fields used: <REG.field from rtl/regmap/regmap.yaml>

## Requirements
Each requirement is testable: conditions, expected behaviour, tolerance or limit. Sim-point limits are copied from here.

| ID | Requirement | Limit |
|---|---|---|
| REQ-<block>-01 | When <condition>, <output> shall <behaviour> within <n> cycles. | <n> cycles max |
| REQ-<block>-02 | <...> | <...> |

## Out of scope
- <what the block explicitly does not do>
