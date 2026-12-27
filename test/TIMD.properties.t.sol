// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {TIMD} from "../src/TIMD.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {TIMDTestSupport, TIMDVm} from "./helpers/TIMDTestSupport.sol";

contract TIMDCreate2Factory {
    function deploy(bytes32 salt) external returns (TIMD) {
        return new TIMD{salt: salt}();
    }
}

contract TIMDRejectingReceiver {
    fallback() external {
        revert("ERC20 transfers must not call the recipient");
    }
}

/// forge-config: default.fuzz.runs = 1000
contract TIMDPropertiesTest is TIMDTestSupport {
    address private constant ALICE = address(0xA11CE);
    address private constant BOB = address(0xB0B);
    address private constant SPENDER = address(0xCA11);
    TIMD private token;

    function setUp() public {
        token = new TIMD();
    }

    function testFuzzCreate2MintsOnlyToImmediateFactory(bytes32 salt) public {
        TIMDCreate2Factory factory = new TIMDCreate2Factory();
        vm.recordLogs();
        vm.prank(ALICE, BOB);
        TIMD created = factory.deploy(salt);
        _assertTransferLog(address(created), address(0), address(factory), SUPPLY);
        assertEq(created.totalSupply(), SUPPLY, "factory deployment supply");
        assertEq(created.balanceOf(address(factory)), SUPPLY, "immediate creator must own all tokens");
        assertEq(created.balanceOf(ALICE), 0, "factory caller received mint");
        assertEq(created.balanceOf(BOB), 0, "tx.origin received mint");
        assertEq(created.balanceOf(address(this)), 0, "test contract received mint");
        assertEq(token.balanceOf(address(this)), SUPPLY, "another deployment's supply changed");
    }

    function testOneBaseUnitCanMoveAndReturn() public {
        require(token.transfer(ALICE, 1), "one-unit transfer");
        assertEq(token.balanceOf(ALICE), 1, "dust rounded away");
        vm.prank(ALICE);
        require(token.transfer(address(this), 1), "one-unit return");
        assertEq(token.balanceOf(ALICE), 0, "dust left behind");
        assertEq(token.balanceOf(address(this)), SUPPLY, "round trip lost value");
        assertEq(token.totalSupply(), SUPPLY, "dust movement changed supply");
    }

    function testSelfTransferStillRequiresSufficientBalance() public {
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), SUPPLY, SUPPLY + 1)
        );
        token.transfer(address(this), SUPPLY + 1);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, ALICE, 0, 1));
        vm.prank(ALICE);
        token.transfer(ALICE, 1);
        assertEq(token.balanceOf(address(this)), SUPPLY, "failed self-transfer moved funds");
        assertEq(token.balanceOf(ALICE), 0, "empty self-transfer minted funds");
    }

    function testMaximumFiniteAllowanceIsConsumed() public {
        uint256 approval = type(uint256).max - 1;
        require(token.approve(SPENDER, approval), "large finite approval");
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), ALICE, 1), "first spend");
        assertEq(token.allowance(address(this), SPENDER), approval - 1, "max minus one treated as infinite");
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), ALICE, SUPPLY - 1), "remaining supply");
        assertEq(token.allowance(address(this), SPENDER), approval - SUPPLY, "cumulative allowance consumption");
        assertEq(token.balanceOf(ALICE), SUPPLY, "full supply arrived short");

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, 1);
        assertEq(token.allowance(address(this), SPENDER), approval - SUPPLY, "failed spend consumed allowance");
    }

    function testInfiniteApprovalCanBeReducedAndRevoked() public {
        require(token.approve(SPENDER, type(uint256).max), "infinite approval");
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), ALICE, 1), "infinite spend");
        assertEq(token.allowance(address(this), SPENDER), type(uint256).max, "infinite approval decreased");

        require(token.approve(SPENDER, 1), "replace infinite approval");
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 1, 2));
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, 2);
        assertEq(token.allowance(address(this), SPENDER), 1, "replacement lost");
        require(token.approve(SPENDER, 0), "revoke approval");
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, 1);
        assertEq(token.balanceOf(ALICE), 1, "revoked spender moved value");
        assertEq(token.balanceOf(address(this)), SUPPLY - 1, "revoked spender debited owner");
    }

    function testConsumedAllowanceCannotBeReplayedButCanBeRenewed() public {
        require(token.approve(SPENDER, 1), "approve");
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), ALICE, 1), "spend once");
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, 1);
        require(token.approve(SPENDER, 1), "renew");
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), BOB, 1), "spend renewed allowance");
        assertEq(token.allowance(address(this), SPENDER), 0, "renewed allowance not consumed");
        assertEq(token.balanceOf(ALICE), 1, "first spend changed");
        assertEq(token.balanceOf(BOB), 1, "renewed spend missing");
        assertEq(token.balanceOf(address(this)), SUPPLY - 2, "replayed debit");
    }

    function testContractRecipientNeedsNoCallback() public {
        TIMDRejectingReceiver receiver = new TIMDRejectingReceiver();
        require(token.transfer(address(receiver), 1), "direct transfer called recipient");
        require(token.approve(SPENDER, 1), "approve");
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), address(receiver), 1), "delegated transfer called recipient");
        assertEq(token.balanceOf(address(receiver)), 2, "contract balance");
        assertEq(token.balanceOf(address(this)), SUPPLY - 2, "sender balance");
        assertEq(token.allowance(address(this), SPENDER), 0, "spent approval");
    }

    function testTokenAddressCanReceiveTokensWithoutBurningSupply() public {
        require(token.transfer(address(token), 1), "token recipient");
        require(token.approve(SPENDER, SUPPLY - 1), "approve remainder");
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), address(token), SUPPLY - 1), "delegated token recipient");
        assertEq(token.balanceOf(address(token)), SUPPLY, "token-held balance");
        assertEq(token.balanceOf(address(this)), 0, "sender not fully debited");
        assertEq(token.totalSupply(), SUPPLY, "transfer to token was treated as a burn");
    }

    function testZeroApprovalToZeroSpenderReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        token.approve(address(0), 0);
        assertEq(token.allowance(address(this), address(0)), 0, "zero spender approval");
    }

    function testZeroDelegatedTransferToZeroRecipientRevertsWithInfiniteApproval() public {
        require(token.approve(SPENDER, type(uint256).max), "approve");
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(SPENDER);
        token.transferFrom(address(this), address(0), 0);
        assertEq(token.allowance(address(this), SPENDER), type(uint256).max, "infinite approval changed on failure");
        assertEq(token.balanceOf(address(this)), SUPPLY, "zero transfer moved balance");
        assertEq(token.totalSupply(), SUPPLY, "zero transfer changed supply");
    }

    function testMaximumSpendWithInfiniteApprovalFailsForBalanceAndPreservesApproval() public {
        require(token.approve(SPENDER, type(uint256).max), "approve");
        vm.expectRevert(
            abi.encodeWithSelector(
                IERC20Errors.ERC20InsufficientBalance.selector, address(this), SUPPLY, type(uint256).max
            )
        );
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, type(uint256).max);
        assertEq(token.allowance(address(this), SPENDER), type(uint256).max, "unlimited approval consumed");
        assertEq(token.balanceOf(address(this)), SUPPLY, "maximum spend debited owner");
        assertEq(token.balanceOf(ALICE), 0, "maximum spend credited receiver");
    }

    function testFuzzZeroCallerCannotTransferOrApprove(uint256 amount) public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSender.selector, address(0)));
        vm.prank(address(0));
        token.transfer(ALICE, amount);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0)));
        vm.prank(address(0));
        token.approve(SPENDER, amount);
        assertEq(token.balanceOf(address(0)), 0, "zero sender acquired tokens");
        assertEq(token.allowance(address(0), SPENDER), 0, "zero approver acquired allowance");
        assertEq(token.balanceOf(ALICE), 0, "invalid sender minted tokens");
        assertEq(token.totalSupply(), SUPPLY, "zero caller changed supply");
    }

    function testFuzzTransferFromAliases(uint8 aliasSeed, uint256 amount, uint256 approval, bool unlimited) public {
        uint256 aliasKind = bound(aliasSeed, 0, 4);
        address owner = address(this);
        address spender = aliasKind == 1 || aliasKind == 4 ? owner : SPENDER;
        address recipient = aliasKind == 2 || aliasKind == 4 ? owner : aliasKind == 3 ? spender : ALICE;
        amount = bound(amount, 0, SUPPLY);
        approval = unlimited ? type(uint256).max : bound(approval, amount, type(uint256).max - 1);
        require(token.approve(spender, approval), "approve aliased caller");
        vm.recordLogs();
        vm.prank(spender);
        require(token.transferFrom(owner, recipient, amount), "delegated alias transfer");
        _assertTransferLog(address(token), owner, recipient, amount);
        assertEq(token.balanceOf(owner), owner == recipient ? SUPPLY : SUPPLY - amount, "aliased owner balance");
        assertEq(token.balanceOf(recipient), owner == recipient ? SUPPLY : amount, "aliased recipient balance");
        assertEq(token.allowance(owner, spender), unlimited ? approval : approval - amount, "aliased allowance");
        assertEq(token.totalSupply(), SUPPLY, "alias transfer changed supply");
    }

    function testFuzzApprovalReplacementIsIsolated(uint256 original, uint256 replacement, uint256 unrelated) public {
        require(token.approve(SPENDER, original), "initial allowance");
        require(token.approve(BOB, unrelated), "other spender allowance");
        vm.prank(ALICE);
        require(token.approve(SPENDER, unrelated), "other owner allowance");
        vm.recordLogs();
        require(token.approve(SPENDER, replacement), "replace allowance");
        _assertApprovalLog(address(this), SPENDER, replacement);
        vm.recordLogs();
        require(token.approve(SPENDER, replacement), "repeat approval");
        _assertApprovalLog(address(this), SPENDER, replacement);
        assertEq(token.allowance(address(this), SPENDER), replacement, "approval did not replace");
        assertEq(token.allowance(address(this), BOB), unrelated, "other spender's allowance changed");
        assertEq(token.allowance(ALICE, SPENDER), unrelated, "other owner's allowance changed");
        assertEq(token.balanceOf(address(this)), SUPPLY, "approval debited tokens");
        assertEq(token.balanceOf(ALICE), 0, "approval credited tokens");
        assertEq(token.totalSupply(), SUPPLY, "approval changed supply");
    }

    function testFuzzFailedSpendRollsBackFiniteOrInfiniteAllowance(uint256 held, uint256 amount, bool unlimited)
        public
    {
        held = bound(held, 0, SUPPLY);
        amount = bound(amount, held + 1, type(uint256).max);
        require(token.transfer(ALICE, held), "fund holder");
        uint256 approval = unlimited ? type(uint256).max : amount;
        vm.prank(ALICE);
        require(token.approve(SPENDER, approval), "approve more than balance");
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, ALICE, held, amount));
        vm.prank(SPENDER);
        token.transferFrom(ALICE, BOB, amount);
        assertEq(token.allowance(ALICE, SPENDER), approval, "failure consumed allowance");
        assertEq(token.balanceOf(ALICE), held, "failure debited holder");
        assertEq(token.balanceOf(BOB), 0, "failure credited recipient");
        assertEq(token.balanceOf(address(this)), SUPPLY - held, "failure changed third party balance");
        assertEq(token.totalSupply(), SUPPLY, "failure changed supply");
    }

    function testFuzzInsufficientAllowanceWithSufficientBalanceIsAtomic(uint256 held, uint256 approval) public {
        held = bound(held, 1, SUPPLY);
        approval = bound(approval, 0, held - 1);
        require(token.transfer(ALICE, held), "fund holder");
        vm.prank(ALICE);
        require(token.approve(SPENDER, approval), "approve limited amount");
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, approval, approval + 1)
        );
        vm.prank(SPENDER);
        token.transferFrom(ALICE, BOB, approval + 1);
        assertEq(token.allowance(ALICE, SPENDER), approval, "allowance changed on failure");
        assertEq(token.balanceOf(ALICE), held, "holder lost tokens");
        assertEq(token.balanceOf(BOB), 0, "unauthorized recipient gained tokens");
        assertEq(token.balanceOf(address(this)), SUPPLY - held, "third party lost tokens");
    }

    function testFuzzRepeatedRoundTripsRestoreBalances(uint256 initialBob, uint256 amount, uint8 cycles) public {
        initialBob = bound(initialBob, 0, SUPPLY);
        uint256 initialAlice = SUPPLY - initialBob;
        amount = bound(amount, 0, initialAlice);
        cycles = uint8(bound(cycles, 1, 8));
        require(token.transfer(ALICE, initialAlice), "fund alice");
        require(token.transfer(BOB, initialBob), "fund bob");
        for (uint256 i; i < cycles; ++i) {
            vm.prank(ALICE);
            require(token.transfer(BOB, amount), "outbound transfer");
            assertEq(token.balanceOf(ALICE), initialAlice - amount, "outbound debit");
            assertEq(token.balanceOf(BOB), initialBob + amount, "outbound credit");
            vm.prank(BOB);
            require(token.transfer(ALICE, amount), "return transfer");
            assertEq(token.balanceOf(ALICE), initialAlice, "round trip lost or created tokens for alice");
            assertEq(token.balanceOf(BOB), initialBob, "round trip lost or created tokens for bob");
            assertEq(token.totalSupply(), SUPPLY, "round trip changed supply");
        }
        assertEq(token.balanceOf(address(this)), 0, "round trip credited deployer");
    }

    function testFuzzSplitSpendingEqualsSingleSpending(uint256 amount, uint256 first) public {
        TIMD split = new TIMD();
        amount = bound(amount, 0, SUPPLY);
        first = bound(first, 0, amount);
        require(token.approve(SPENDER, amount), "single approval");
        require(split.approve(SPENDER, amount), "split approval");
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), ALICE, amount), "single spend");
        vm.prank(SPENDER);
        require(split.transferFrom(address(this), ALICE, first), "first split spend");
        vm.prank(SPENDER);
        require(split.transferFrom(address(this), ALICE, amount - first), "second split spend");
        assertEq(token.balanceOf(ALICE), amount, "single credit");
        assertEq(split.balanceOf(ALICE), token.balanceOf(ALICE), "split credits differ");
        assertEq(split.balanceOf(address(this)), token.balanceOf(address(this)), "split debits differ");
        assertEq(token.balanceOf(address(this)), SUPPLY - amount, "single debit");
        assertEq(token.allowance(address(this), SPENDER), 0, "single allowance not fully consumed");
        assertEq(split.allowance(address(this), SPENDER), 0, "split allowance not fully consumed");
        assertEq(token.totalSupply(), SUPPLY, "single supply");
        assertEq(split.totalSupply(), SUPPLY, "split supply");
    }

    function _assertTransferLog(address emitter, address from, address to, uint256 amount) private {
        TIMDVm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "expected exactly one transfer event");
        require(logs[0].emitter == emitter, "wrong transfer emitter");
        assertEq(logs[0].topics.length, 3, "wrong transfer topic count");
        require(logs[0].topics[0] == keccak256("Transfer(address,address,uint256)"), "wrong transfer signature");
        require(logs[0].topics[1] == bytes32(uint256(uint160(from))), "wrong indexed sender");
        require(logs[0].topics[2] == bytes32(uint256(uint160(to))), "wrong indexed recipient");
        assertBytesEq(logs[0].data, abi.encode(amount), "wrong transfer amount");
    }

    function _assertApprovalLog(address owner, address spender, uint256 amount) private {
        TIMDVm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "expected exactly one approval event");
        require(logs[0].emitter == address(token), "wrong approval emitter");
        assertEq(logs[0].topics.length, 3, "wrong approval topic count");
        require(logs[0].topics[0] == keccak256("Approval(address,address,uint256)"), "wrong approval signature");
        require(logs[0].topics[1] == bytes32(uint256(uint160(owner))), "wrong indexed owner");
        require(logs[0].topics[2] == bytes32(uint256(uint160(spender))), "wrong indexed spender");
        assertBytesEq(logs[0].data, abi.encode(amount), "wrong approval amount");
    }
}
