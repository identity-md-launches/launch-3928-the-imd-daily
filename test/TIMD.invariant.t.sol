// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {TIMD} from "../src/TIMD.sol";
import {TIMDHandler} from "./handlers/TIMDHandler.sol";
import {TIMDTestSupport} from "./helpers/TIMDTestSupport.sol";

/// forge-config: default.invariant.runs = 256
/// forge-config: default.invariant.depth = 96
contract TIMDInvariantTest is TIMDTestSupport {
    TIMDHandler private handler;
    TIMD private token;

    // Foundry's invariant targeting ABI, without requiring an additional test library.
    struct FuzzSelector {
        address addr;
        bytes4[] selectors;
    }

    function setUp() public {
        handler = new TIMDHandler();
        token = handler.token();
    }

    function targetContracts() public view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function targetSelectors() public view returns (FuzzSelector[] memory targets) {
        bytes4[] memory selectors = new bytes4[](14);
        selectors[0] = handler.transfer.selector;
        selectors[1] = handler.selfTransfer.selector;
        selectors[2] = handler.approve.selector;
        selectors[3] = handler.transferFrom.selector;
        selectors[4] = handler.approveAndSpend.selector;
        selectors[5] = handler.revoke.selector;
        selectors[6] = handler.transferAboveBalance.selector;
        selectors[7] = handler.spendAboveAllowance.selector;
        selectors[8] = handler.spendAboveBalance.selector;
        selectors[9] = handler.invalidRecipient.selector;
        selectors[10] = handler.invalidApproval.selector;
        selectors[11] = handler.unauthorizedSpend.selector;
        selectors[12] = handler.administrativeCall.selector;
        selectors[13] = handler.roundTrip.selector;
        targets = new FuzzSelector[](1);
        targets[0] = FuzzSelector(address(handler), selectors);
    }

    function invariant_fixedSupplyAndBalanceConservation() public view {
        assertEq(token.totalSupply(), SUPPLY, "supply changed after construction");
        uint256 sum;
        for (uint256 i; i < 5; ++i) {
            sum += token.balanceOf(handler.actors(i));
        }
        assertEq(sum, SUPPLY, "tokens created, destroyed, or moved outside the actor set");
        assertEq(token.balanceOf(address(0)), 0, "zero address acquired tokens");
        assertEq(token.balanceOf(handler.OUTSIDER()), 0, "unapproved outsider acquired tokens");
        assertEq(token.balanceOf(address(token)), 0, "token collected an unrequested fee");
        assertEq(token.INITIAL_SUPPLY(), SUPPLY, "initial supply constant");
        assertEq(token.decimals(), 18, "decimals changed");
        assertBytesEq(bytes(token.name()), bytes("The IMD Daily"), "name changed");
        assertBytesEq(bytes(token.symbol()), bytes("TIMD"), "symbol changed");
    }

    function invariant_balancesAndAllowancesMatchAuthorizedActions() public view {
        for (uint256 i; i < 5; ++i) {
            address owner = handler.actors(i);
            assertEq(token.balanceOf(owner), handler.expectedBalance(owner), "holder balance differs from model");
            for (uint256 j; j < 5; ++j) {
                address spender = handler.actors(j);
                assertEq(
                    token.allowance(owner, spender),
                    handler.expectedAllowance(owner, spender),
                    "allowance differs from approvals and authorized spending"
                );
            }
            assertEq(token.allowance(owner, address(0)), 0, "zero spender acquired allowance");
            assertEq(token.allowance(address(0), owner), 0, "zero owner acquired allowance");
            assertEq(token.allowance(owner, handler.OUTSIDER()), 0, "outsider acquired allowance");
        }
    }

    function invariant_validCallsSucceedAndInvalidCallsRevert() public view {
        require(!handler.unexpectedOutcome(), "unexpected success, revert, return data, or intermediate accounting");
    }

    /// @dev A holder must still be able to move its entire balance after any random history.
    function afterInvariant() public {
        for (uint256 i; i < 5; ++i) {
            handler.roundTrip(i, (i + 1) % 5, 2);
        }
        _assertAll();
    }

    function testKnownSequenceMixesSuccessFailureAndRecovery() public {
        handler.transfer(0, 1, 1);
        handler.selfTransfer(1, 2);
        handler.transferFrom(2, 3, 4, 1);
        handler.approveAndSpend(1, 2, 3, 1, false);
        handler.approveAndSpend(3, 4, 0, 1, true);
        _assertAll();

        handler.spendAboveBalance(0, 1, false);
        handler.spendAboveBalance(0, 1, true);
        handler.spendAboveAllowance(1, 2, 10);
        handler.transferAboveBalance(2, 3, type(uint256).max);
        handler.invalidRecipient(3, 4, 1, true);
        handler.invalidRecipient(3, 4, 0, false);
        handler.invalidApproval(4, type(uint256).max);
        handler.unauthorizedSpend(0, 4);
        handler.administrativeCall(0, 4, 1, 0);
        handler.revoke(0, 1);
        _assertAll();

        handler.approve(0, 1, 2); // unlimited approval after a revocation
        handler.transferFrom(0, 1, 2, 1);
        handler.roundTrip(2, 3, 2);
        _assertAll();
        require(handler.transfers() > 0 && handler.delegatedTransfers() > 0, "no successful value movement");
        require(handler.rejectedCalls() >= 10, "failure paths were not exercised");
    }

    function _assertAll() private view {
        invariant_fixedSupplyAndBalanceConservation();
        invariant_balancesAndAllowancesMatchAuthorizedActions();
        invariant_validCallsSucceedAndInvalidCallsRevert();
    }
}
