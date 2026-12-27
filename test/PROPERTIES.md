# TIMD test properties

The existing `TIMD.t.sol` tests remain in place. Its transfer fuzz test now checks
zero-address rejection and self-transfers instead of returning without assertions
for those inputs. New tests use the existing project's minimal-cheatcode approach;
no additional dependency, RPC, environment input, or configuration change is needed.

## Property selection

The supplied Foundry, Pashov fizz, and Trail of Bits references informed these
checks. The five discovery perspectives were applied to TIMD and its inherited
ERC-20 implementation:

| Perspective | Property and basis | Coverage |
| --- | --- | --- |
| Conservation | The specified constructor supply is exactly `10^27` base units; it never changes, and all balances sum to it (`src/TIMD.sol:9`, `src/TIMD.sol:13`). | Fixed-supply invariant, per-holder ledger, full-supply and one-unit transfers. |
| State transitions | An approval replaces one owner/spender pair. A finite allowance is consumed only by successful spending; unlimited approval remains unlimited (`ERC20.sol:127`, `ERC20.sol:149`, `ERC20.sol:301`). | Full allowance matrix invariant, replacement/revocation, failure rollback, caller/recipient alias cases, replay after exhaustion. |
| Round trips | A transfer out and back restores both balances exactly. Splitting delegated spending has the same final result as spending once (`ERC20.sol:104`, `ERC20.sol:183`). | Stateful round trips, repeated fuzzed cycles, split-versus-single spending. No conversion or rounding tolerance applies to this token. |
| Adversarial inputs | An unapproved caller cannot spend; invalid addresses and excessive amounts fail without changing balances or allowances. Every holder can still move its whole balance after a sequence (`ERC20.sol:166`, `ERC20.sol:183`, `ERC20.sol:280`, `ERC20.sol:301`). | Invalid-call handlers, outsider spending, admin-selector probes, post-sequence full-balance round trips. |
| Token semantics | Constructor minting goes to the immediate creator, including CREATE2 factories. Transfers and approvals return true and emit the expected indexed events. Self/zero transfers preserve accounting. | Existing constructor/event tests plus CREATE2, alias, event-payload, zero, one-unit, full-supply, maximum-finite and unlimited-allowance cases. |

`ERC20.sol` above refers to the vendored
`lib/openzeppelin-contracts/contracts/token/ERC20/ERC20.sol`.

## Stateful campaign

`TIMD.invariant.t.sol` targets only the 14 action selectors of `TIMDHandler`.
The handler deploys the actual TIMD contract and distributes its constructor mint
among five actors, including the deployer. It seeds one finite and one unlimited
approval so successful delegated spending is reachable immediately.

Expected balances and allowances are maintained independently from requested
actions. They are never reset to match values read from the token. All successful
transfers stay within the five actors, so the balance sum is exhaustive. Other
recipient types, including a rejecting contract and the token itself, are tested
separately in `TIMD.properties.t.sol`.

The runner mixes transfers, self-transfers, approvals, spending existing
allowances, newly approved spending, revocation, round trips, and invalid calls.
Amounts revisit zero, one base unit, the available maximum, maximum minus one,
and bounded arbitrary values. Approvals also exercise both `uint256.max` and
`uint256.max - 1`. The allowance model covers every actor pair, including an
owner approving itself.

Unexpected success, reverts, return data, or intermediate accounting set a sticky
failure flag checked by an invariant. Expected failures are caught and their exact
custom errors checked. This avoids relying on `fail_on_revert`: Foundry must not
silently discard an assertion failure inside a handler. Valid approvals are checked
before dependent spending, so a failed preparation cannot cause model underflow
and roll back that flag. A deterministic mixed sequence also exercises success,
rejection, and recovery paths.

Inline settings use 256 invariant runs of depth 96, and 1,000 cases per new fuzz
property. After each sequence, every actor's entire remaining balance is sent out
and returned, followed by all accounting checks. The campaign makes no assumptions
about a particular random selector being chosen in every run.

## Scope and reproduction

The supplied protected checks were reviewed for constructor recipient, supply,
exact transfers, and absence of privileged token operations. Those properties are
covered locally. The platform's Uniswap/launch contracts are not present in this
token repository; this suite does not claim end-to-end DEX integration coverage.

TIMD and its inherited public methods have no `gasleft()` checks, fixed-gas
external calls, or caught external-call failures. The supplied `WalletGas` helper
therefore has no applicable production entrypoint. Low-level calls in the test
handler are solely for observing expected failures.

Run without network access, keeping generated artifacts inside the disposable
scratch directory:

```sh
forge build --offline --out test/scratch/out --cache-path test/scratch/cache
FOUNDRY_FUZZ_SEED=0x0e6a706c263921d096ece2f6c8f0ad433e6c51510078b58e97ead37a444d9050 \
FOUNDRY_FUZZ_FAILURE_PERSIST_DIR=test/scratch/fuzz \
FOUNDRY_INVARIANT_FAILURE_PERSIST_DIR=test/scratch/invariant \
forge test --offline --out test/scratch/out --cache-path test/scratch/cache
```

No submitted source imports anything under `test/scratch/` or `.imd/reads/`.
