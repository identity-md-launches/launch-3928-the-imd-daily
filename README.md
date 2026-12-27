# The IMD Daily (TIMD)

TIMD is an immutable, standard ERC-20 token. Its constructor mints the entire
**1,000,000,000 TIMD** supply to the immediate deployer (`msg.sender`) once.
It uses the vendored, unchanged OpenZeppelin Contracts v5.1.0 ERC20 implementation.

| Parameter | Value |
| --- | --- |
| Solidity contract | `src/TIMD.sol:TIMD` |
| Name | `The IMD Daily` |
| Symbol | `TIMD` |
| Decimals | `18` |
| Supply in base units | `1000000000000000000000000000` (10^27) |
| Constructor arguments | None |
| Constructor ETH value | Zero |
| Compiler | Solidity `0.8.26` |
| EVM target | Cancun |
| Optimizer | Enabled, 200 runs |
| Bytecode metadata hash | None |

## Behavior and assumptions

The requested token has ordinary ERC-20 transfer and approval behavior. There are
no transfer taxes, fees, rebases, restrictions on trading, public mint or burn
functions, owner, pause, blacklist, seizure, upgrade, initialization, or recovery
functions. The supply remains exactly 10^27 base units for the contract's lifetime.
The mint emits `Transfer(address(0), deployer, 10^27)`.

Transfers return `true` and emit `Transfer`; approvals return `true` and emit
`Approval`. Invalid transfers revert with OpenZeppelin's ERC-6093 custom errors.
Zero-value transfers are allowed, but transfers to the zero address are rejected.
Self-transfers preserve balances. `approve` replaces the previous allowance;
approving zero revokes it. Finite allowances decrease on `transferFrom`, including
self-transfers, while `type(uint256).max` is treated as an unlimited allowance.
OpenZeppelin v5 does not emit `Approval` when spending an allowance. Approvals can
exceed the holder's balance, but spending still requires sufficient funds.

The token makes no external calls or recipient callbacks. It needs no oracles,
RPC endpoints, signatures, external contract addresses, or post-deployment setup.
The deployment target must support Cancun bytecode.

## Build and verification

With Foundry and the pinned Solidity compiler available, the project builds and
tests without network access. All Solidity dependencies are ordinary files under
`lib/`; there are no submodules or package installation steps. The test suite
uses a small local Foundry cheatcode interface rather than a downloaded test library.

```sh
forge build
FOUNDRY_FUZZ_SEED=0x0e6a706c263921d096ece2f6c8f0ad433e6c51510078b58e97ead37a444d9050 forge test
forge fmt --check
```

Tests cover metadata and constructor mint events, factory deployment and exact
distribution, transfer and approval events, full/zero/self transfers, allowance
replacement/revocation, finite and unlimited delegated spending, unauthorized
spending, invalid recipients, insufficient funds, rollback of allowance on
failure, absent administrative entrypoints, and rejection of ETH. Four fuzz
properties run 512 cases each, including 48-action mixed transfer sequences
compared to an independent balance model and supply conservation after every step.
The factory distribution test models exact token movements; it is not a DEX
integration test. The supplied protected launch harness is a separate verifier
input with dependencies and configuration not included in this project.

## Deployment and operational responsibilities

Deploy `TIMD` directly from its compiled creation bytecode, with no constructor
arguments or ETH. The **immediate creator**, rather than `tx.origin` or a separately
nominated owner, receives all tokens. When the launch factory creates the token,
the factory receives the full supply and performs the launch distribution. The
token itself makes no launch allocations and does not create liquidity pools.
The assigned launch network is Ethereum (chain ID 1); the factory, distributor,
pool setup and launch economics are handled by the separate launch process.

Before release, the deployment operator must review the source and build settings,
confirm the creation bytecode and creator, and arrange independent security review.
After deployment, the operator should verify source on the explorer and check
name, symbol, decimals, supply, mint event, and initial factory balance before
distribution. No deployment, transaction signing, or live-chain verification is
performed by this repository's tests.

### After launch

There are no owner settings or maintenance transactions. Distribution and
liquidity operations belong to the launch process; custody of distributed tokens
belongs to their holders. Holders must check recipient addresses and approval
targets, prefer bounded allowances, and revoke unused approvals. Replacing a
nonzero allowance carries the standard ERC-20 transaction-ordering risk; revoke
and confirm it before granting a replacement when appropriate.

Ordinary ETH transfers revert. Forced ETH and tokens accidentally sent to the
TIMD contract cannot be recovered. The absence of administrative recovery or
upgrade powers means deployment mistakes cannot be corrected in place.

Foundry build, unit tests, fuzz tests, and formatting checks are the local
verification scope. Slither and Mythril were not run; tests and checklist review
do not constitute an independent audit.
