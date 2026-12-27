// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {TIMD} from "../../src/TIMD.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {TIMDTestSupport} from "../helpers/TIMDTestSupport.sol";

/// @dev All transfers stay within five actors, making the sum of balances exhaustive.
/// Ghosts start from the specified mint and change only for authorized test actions;
/// they are never resynchronized from the token's reported balances or allowances.
contract TIMDHandler is TIMDTestSupport {
    TIMD public immutable token;
    address[5] public actors;
    address public constant OUTSIDER = address(0x60001);
    mapping(address => uint256) public expectedBalance;
    mapping(address => mapping(address => uint256)) public expectedAllowance;

    // Sticky failure: a reverted handler assertion could otherwise be ignored by
    // Foundry's default fail_on_revert=false. Unexpected token outcomes never revert
    // this handler and cannot disappear when a later call restores the state.
    bool public unexpectedOutcome;
    uint256 public transfers;
    uint256 public delegatedTransfers;
    uint256 public approvals;
    uint256 public rejectedCalls;

    constructor() {
        token = new TIMD();
        actors = [address(this), address(0x10001), address(0x10002), address(0x10003), address(0x10004)];
        expectedBalance[address(this)] = SUPPLY;
        for (uint256 i = 1; i < actors.length; ++i) {
            require(token.transfer(actors[i], SUPPLY / actors.length), "initial distribution");
            expectedBalance[address(this)] -= SUPPLY / actors.length;
            expectedBalance[actors[i]] = SUPPLY / actors.length;
        }
        // Both finite and unlimited spending are reachable from the first random call.
        _approve(actors[0], actors[1], SUPPLY / actors.length);
        _approve(actors[2], actors[3], type(uint256).max);
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amountSeed) external {
        address from = _actor(fromSeed);
        _transfer(from, _actor(toSeed), _amount(amountSeed, expectedBalance[from]));
    }

    function selfTransfer(uint256 actorSeed, uint256 amountSeed) external {
        address actor = _actor(actorSeed);
        _transfer(actor, actor, _amount(amountSeed, expectedBalance[actor]));
    }

    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 amountSeed) external {
        uint256 choice = amountSeed % 6;
        uint256 amount = choice == 0
            ? 0
            : choice == 1
                ? 1
                : choice == 2 ? type(uint256).max : choice == 3 ? type(uint256).max - 1 : bound(amountSeed, 0, SUPPLY);
        _approve(_actor(ownerSeed), _actor(spenderSeed), amount);
    }

    /// @dev Spend existing approvals: this preserves dependencies across random calls.
    function transferFrom(uint256 ownerSeed, uint256 spenderSeed, uint256 toSeed, uint256 amountSeed) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        uint256 maximum = expectedBalance[owner];
        uint256 allowed = expectedAllowance[owner][spender];
        if (allowed < maximum) maximum = allowed;
        _transferFrom(owner, spender, _actor(toSeed), _amount(amountSeed, maximum));
    }

    /// @dev Also guarantee productive delegated calls when a random pair has no prior approval.
    function approveAndSpend(uint256 ownerSeed, uint256 spenderSeed, uint256 toSeed, uint256 amountSeed, bool unlimited)
        external
    {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        uint256 amount = _amount(amountSeed, expectedBalance[owner]);
        if (!_approve(owner, spender, unlimited ? type(uint256).max : amount)) return;
        _transferFrom(owner, spender, _actor(toSeed), amount);
    }

    function revoke(uint256 ownerSeed, uint256 spenderSeed) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        if (!_approve(owner, spender, 0)) return;
        _reject(
            spender,
            abi.encodeCall(token.transferFrom, (owner, spender, 1)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, 0, 1)
        );
    }

    function transferAboveBalance(uint256 ownerSeed, uint256 toSeed, uint256 amountSeed) external {
        address owner = _actor(ownerSeed);
        uint256 balance = expectedBalance[owner];
        uint256 amount = bound(amountSeed, balance + 1, type(uint256).max);
        _reject(
            owner,
            abi.encodeCall(token.transfer, (_actor(toSeed), amount)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, owner, balance, amount)
        );
    }

    function spendAboveAllowance(uint256 ownerSeed, uint256 spenderSeed, uint256 amountSeed) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        uint256 allowed = bound(amountSeed, 0, SUPPLY);
        if (!_approve(owner, spender, allowed)) return;
        _reject(
            spender,
            abi.encodeCall(token.transferFrom, (owner, spender, allowed + 1)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, allowed, allowed + 1)
        );
    }

    function spendAboveBalance(uint256 ownerSeed, uint256 spenderSeed, bool unlimited) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        uint256 balance = expectedBalance[owner];
        uint256 amount = balance + 1;
        if (!_approve(owner, spender, unlimited ? type(uint256).max : amount)) return;
        _reject(
            spender,
            abi.encodeCall(token.transferFrom, (owner, spender, amount)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, owner, balance, amount)
        );
    }

    function invalidRecipient(uint256 ownerSeed, uint256 spenderSeed, uint256 amountSeed, bool delegated) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        uint256 amount = _amount(amountSeed, expectedBalance[owner]);
        bytes memory reason = abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0));
        if (delegated) {
            if (!_approve(owner, spender, amount)) return;
            _reject(spender, abi.encodeCall(token.transferFrom, (owner, address(0), amount)), reason);
        } else {
            _reject(owner, abi.encodeCall(token.transfer, (address(0), amount)), reason);
        }
    }

    function invalidApproval(uint256 ownerSeed, uint256 amount) external {
        _reject(
            _actor(ownerSeed),
            abi.encodeCall(token.approve, (address(0), amount)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0))
        );
    }

    function unauthorizedSpend(uint256 ownerSeed, uint256 toSeed) external {
        _reject(
            OUTSIDER,
            abi.encodeCall(token.transferFrom, (_actor(ownerSeed), _actor(toSeed), 1)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, OUTSIDER, 0, 1)
        );
    }

    /// @dev No mint, burn, pause, seizure, or ownership power may emerge after a sequence.
    function administrativeCall(uint256 callerSeed, uint256 holderSeed, uint256 amount, uint256 selectorSeed) external {
        address holder = _actor(holderSeed);
        bytes[8] memory data = [
            abi.encodeWithSignature("mint(address,uint256)", holder, amount),
            abi.encodeWithSignature("burn(uint256)", amount),
            abi.encodeWithSignature("burnFrom(address,uint256)", holder, amount),
            abi.encodeWithSignature("pause()"),
            abi.encodeWithSignature("blacklist(address)", holder),
            abi.encodeWithSignature("seize(address)", holder),
            abi.encodeWithSignature("initialize(address)", holder),
            abi.encodeWithSignature("transferOwnership(address)", holder)
        ];
        vm.prank(_actor(callerSeed));
        (bool ok,) = address(token).call(data[selectorSeed % data.length]);
        if (ok) unexpectedOutcome = true;
        else ++rejectedCalls;
    }

    /// @dev Two exact transfers must restore balances, including dust and full-balance cycles.
    function roundTrip(uint256 ownerSeed, uint256 peerSeed, uint256 amountSeed) external {
        address owner = _actor(ownerSeed);
        address peer = _actor(peerSeed);
        uint256 amount = _amount(amountSeed, expectedBalance[owner]);
        if (_transfer(owner, peer, amount)) _transfer(peer, owner, amount);
    }

    function _transfer(address from, address to, uint256 amount) private returns (bool) {
        if (!_succeed(from, abi.encodeCall(token.transfer, (to, amount)))) return false;
        _move(from, to, amount);
        ++transfers;
        return true;
    }

    function _transferFrom(address owner, address spender, address to, uint256 amount) private {
        if (!_succeed(spender, abi.encodeCall(token.transferFrom, (owner, to, amount)))) return;
        uint256 allowed = expectedAllowance[owner][spender];
        if (allowed != type(uint256).max) expectedAllowance[owner][spender] = allowed - amount;
        _move(owner, to, amount);
        if (token.allowance(owner, spender) != expectedAllowance[owner][spender]) unexpectedOutcome = true;
        ++delegatedTransfers;
    }

    function _approve(address owner, address spender, uint256 amount) private returns (bool) {
        if (!_succeed(owner, abi.encodeCall(token.approve, (spender, amount)))) return false;
        expectedAllowance[owner][spender] = amount;
        if (token.allowance(owner, spender) != amount) unexpectedOutcome = true;
        ++approvals;
        return true;
    }

    function _move(address from, address to, uint256 amount) private {
        expectedBalance[from] -= amount;
        expectedBalance[to] += amount;
        if (token.balanceOf(from) != expectedBalance[from] || token.balanceOf(to) != expectedBalance[to]) {
            unexpectedOutcome = true;
        }
    }

    function _succeed(address caller, bytes memory data) private returns (bool) {
        vm.prank(caller);
        (bool ok, bytes memory result) = address(token).call(data);
        bool valid = ok && keccak256(result) == keccak256(abi.encode(true));
        if (!valid) unexpectedOutcome = true;
        return valid;
    }

    function _reject(address caller, bytes memory data, bytes memory reason) private {
        vm.prank(caller);
        (bool ok, bytes memory result) = address(token).call(data);
        if (ok || keccak256(result) != keccak256(reason)) unexpectedOutcome = true;
        else ++rejectedCalls;
    }

    function _actor(uint256 seed) private view returns (address) {
        return actors[bound(seed, 0, actors.length - 1)];
    }

    function _amount(uint256 seed, uint256 maximum) private pure returns (uint256) {
        // Explicitly revisit zero, one base unit, full balance, and full balance minus one.
        uint256 choice = seed % 6;
        if (choice == 0) return 0;
        if (choice == 1) return maximum == 0 ? 0 : 1;
        if (choice == 2) return maximum;
        if (choice == 3) return maximum == 0 ? 0 : maximum - 1;
        return bound(seed, 0, maximum);
    }
}
