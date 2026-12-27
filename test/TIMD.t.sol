// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {TIMD} from "../src/TIMD.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

/// @dev Only the Foundry cheatcodes used here; keeps the test suite self-contained.
interface Vm {
    function prank(address sender) external;
    function expectRevert(bytes calldata reason) external;
    function expectEmit(bool topic1, bool topic2, bool topic3, bool data) external;
    function expectEmit(bool topic1, bool topic2, bool topic3, bool data, address emitter) external;
    function deal(address account, uint256 balance) external;
}

/// @dev A contract creator demonstrates the same constructor recipient rule as the launch factory.
contract FactoryHarness {
    function deploy() external returns (TIMD) {
        return new TIMD();
    }

    function distribute(TIMD token, address recipient, uint256 amount) external {
        require(token.transfer(recipient, amount));
    }
}

contract TIMDTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 private constant SUPPLY = 1_000_000_000 * 10 ** 18;
    address private constant ALICE = address(0xA11CE);
    address private constant BOB = address(0xB0B);
    address private constant SPENDER = address(0xCA11);

    TIMD private token;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    function setUp() public {
        token = new TIMD();
    }

    function testMetadataAndInitialSupply() public view {
        require(keccak256(bytes(token.name())) == keccak256("The IMD Daily"), "name");
        require(keccak256(bytes(token.symbol())) == keccak256("TIMD"), "symbol");
        _eq(token.decimals(), 18);
        _eq(token.INITIAL_SUPPLY(), SUPPLY);
        _eq(token.totalSupply(), SUPPLY);
        _eq(token.balanceOf(address(this)), SUPPLY);
        _eq(token.balanceOf(ALICE), 0);
        _eq(token.balanceOf(address(0)), 0);
        _eq(token.allowance(address(this), SPENDER), 0);
    }

    function testConstructorEmitsMintTransfer() public {
        vm.expectEmit(true, true, false, true);
        emit Transfer(address(0), address(this), SUPPLY);
        TIMD fresh = new TIMD();
        _eq(fresh.balanceOf(address(this)), SUPPLY);
    }

    function testFactoryReceivesWholeSupplyAndDistributesExactAmounts() public {
        FactoryHarness factory = new FactoryHarness();
        TIMD launched = factory.deploy();
        _eq(launched.balanceOf(address(factory)), SUPPLY);
        _eq(launched.balanceOf(address(this)), 0);
        // Model the launch's 10% distributor, 80% pool, 10% remainder transfers.
        factory.distribute(launched, ALICE, SUPPLY / 10);
        factory.distribute(launched, BOB, SUPPLY * 8 / 10);
        factory.distribute(launched, SPENDER, SUPPLY / 10);
        _eq(launched.balanceOf(address(factory)), 0);
        _eq(launched.balanceOf(ALICE), SUPPLY / 10);
        _eq(launched.balanceOf(BOB), SUPPLY * 8 / 10);
        _eq(launched.balanceOf(SPENDER), SUPPLY / 10);
        vm.prank(ALICE);
        require(launched.transfer(address(this), SUPPLY / 10));
        vm.prank(BOB);
        require(launched.transfer(SPENDER, 123));
        vm.prank(SPENDER);
        require(launched.transfer(BOB, 123));
        _eq(launched.balanceOf(address(this)), SUPPLY / 10);
        _eq(launched.totalSupply(), SUPPLY);
    }

    function testTransferEmitsEventAndReturnsTrue() public {
        vm.expectEmit(true, true, false, true, address(token));
        emit Transfer(address(this), ALICE, 7 ether);
        require(token.transfer(ALICE, 7 ether));
        _eq(token.balanceOf(ALICE), 7 ether);
        _eq(token.balanceOf(address(this)), SUPPLY - 7 ether);
        _eq(token.totalSupply(), SUPPLY);
    }

    function testTransferEntireSupply() public {
        require(token.transfer(ALICE, SUPPLY));
        _eq(token.balanceOf(ALICE), SUPPLY);
        _eq(token.balanceOf(address(this)), 0);
    }

    function testSelfTransferPreservesBalance() public {
        require(token.transfer(address(this), SUPPLY));
        _eq(token.balanceOf(address(this)), SUPPLY);
    }

    function testZeroTransferFromEmptyAccountEmitsEvent() public {
        vm.expectEmit(true, true, false, true, address(token));
        emit Transfer(ALICE, BOB, 0);
        vm.prank(ALICE);
        require(token.transfer(BOB, 0));
        _eq(token.balanceOf(ALICE), 0);
        _eq(token.balanceOf(BOB), 0);
    }

    function testTransferToZeroRevertsEvenForZeroAmount() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        token.transfer(address(0), 0);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        token.transfer(address(0), 1);
        _eq(token.balanceOf(address(this)), SUPPLY);
    }

    function testTransferAboveBalanceRevertsWithoutMutation() public {
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), SUPPLY, SUPPLY + 1)
        );
        token.transfer(ALICE, SUPPLY + 1);
        _eq(token.balanceOf(address(this)), SUPPLY);
        _eq(token.balanceOf(ALICE), 0);
    }

    function testApprovalReplacementAndRevocation() public {
        vm.expectEmit(true, true, false, true, address(token));
        emit Approval(address(this), SPENDER, 100);
        require(token.approve(SPENDER, 100));
        _eq(token.allowance(address(this), SPENDER), 100);
        require(token.approve(SPENDER, 40));
        _eq(token.allowance(address(this), SPENDER), 40);
        require(token.approve(SPENDER, 0));
        _eq(token.allowance(address(this), SPENDER), 0);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, 1);
    }

    function testApprovalToZeroReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        token.approve(address(0), 1);
    }

    function testApprovalCanExceedBalanceWithoutMovingTokens() public {
        vm.prank(ALICE);
        require(token.approve(SPENDER, type(uint256).max));
        _eq(token.allowance(ALICE, SPENDER), type(uint256).max);
        _eq(token.balanceOf(ALICE), 0);
        _eq(token.balanceOf(address(this)), SUPPLY);
    }

    function testTransferFromConsumesFiniteAllowanceAndEmitsTransfer() public {
        token.approve(SPENDER, 100);
        vm.expectEmit(true, true, false, true, address(token));
        emit Transfer(address(this), ALICE, 60);
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), ALICE, 60));
        _eq(token.balanceOf(ALICE), 60);
        _eq(token.balanceOf(address(this)), SUPPLY - 60);
        _eq(token.allowance(address(this), SPENDER), 40);
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), ALICE, 40));
        _eq(token.allowance(address(this), SPENDER), 0);
    }

    function testInfiniteAllowanceIsNotConsumed() public {
        token.approve(SPENDER, type(uint256).max);
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), ALICE, 1));
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), BOB, SUPPLY - 1));
        _eq(token.allowance(address(this), SPENDER), type(uint256).max);
        _eq(token.balanceOf(address(this)), 0);
    }

    function testTransferFromWithoutApprovalReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, 1);
        _eq(token.balanceOf(address(this)), SUPPLY);
        _eq(token.balanceOf(ALICE), 0);
    }

    function testTransferFromAboveAllowanceRevertsWithoutMutation() public {
        token.approve(SPENDER, 10);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, SPENDER, 10, 11));
        vm.prank(SPENDER);
        token.transferFrom(address(this), ALICE, 11);
        _eq(token.allowance(address(this), SPENDER), 10);
        _eq(token.balanceOf(address(this)), SUPPLY);
    }

    function testTransferFromAboveBalanceRollsBackAllowance() public {
        vm.prank(ALICE);
        token.approve(SPENDER, 10);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, ALICE, 0, 10));
        vm.prank(SPENDER);
        token.transferFrom(ALICE, BOB, 10);
        _eq(token.allowance(ALICE, SPENDER), 10);
        _eq(token.balanceOf(BOB), 0);
    }

    function testTransferFromToZeroRollsBackAllowance() public {
        token.approve(SPENDER, 10);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(SPENDER);
        token.transferFrom(address(this), address(0), 10);
        _eq(token.allowance(address(this), SPENDER), 10);
        _eq(token.balanceOf(address(this)), SUPPLY);
    }

    function testTransferFromZeroSenderReverts() public {
        // Spending a zero allowance validates the approver before reaching the transfer.
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0)));
        token.transferFrom(address(0), ALICE, 0);
    }

    function testZeroTransferFromNeedsNoAllowance() public {
        vm.prank(SPENDER);
        require(token.transferFrom(ALICE, BOB, 0));
        _eq(token.allowance(ALICE, SPENDER), 0);
    }

    function testSelfTransferFromConsumesAllowanceButPreservesBalance() public {
        token.approve(SPENDER, 100);
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), address(this), 100));
        _eq(token.balanceOf(address(this)), SUPPLY);
        _eq(token.allowance(address(this), SPENDER), 0);
    }

    function testHolderAlsoNeedsAllowanceToUseTransferFrom() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(this), 0, 1));
        token.transferFrom(address(this), ALICE, 1);
    }

    function testNoMintBurnOrAdministrativeEntrypoints() public {
        token.transfer(ALICE, 100);
        bytes[12] memory calls = [
            abi.encodeWithSignature("mint(address,uint256)", BOB, 1),
            abi.encodeWithSignature("mint(uint256)", 1),
            abi.encodeWithSignature("burn(uint256)", 1),
            abi.encodeWithSignature("burnFrom(address,uint256)", ALICE, 1),
            abi.encodeWithSignature("pause()"),
            abi.encodeWithSignature("blacklist(address)", ALICE),
            abi.encodeWithSignature("freeze(address)", ALICE),
            abi.encodeWithSignature("seize(address)", ALICE),
            abi.encodeWithSignature("transferOwnership(address)", BOB),
            abi.encodeWithSignature("initialize(address)", BOB),
            abi.encodeWithSignature("upgradeTo(address)", BOB),
            abi.encodeWithSignature("setMinter(address)", BOB)
        ];
        for (uint256 i; i < calls.length; ++i) {
            (bool ok,) = address(token).call(calls[i]);
            require(!ok, "unexpected deployer privilege");
            vm.prank(BOB);
            (ok,) = address(token).call(calls[i]);
            require(!ok, "unexpected public privilege");
        }
        _eq(token.totalSupply(), SUPPLY);
        _eq(token.balanceOf(ALICE), 100);
        vm.prank(ALICE);
        require(token.transfer(BOB, 100));
        _eq(token.balanceOf(BOB), 100);
    }

    function testRejectsEtherAndUnknownCalls() public {
        vm.deal(address(this), 1 ether);
        (bool ok,) = address(token).call{value: 1}("");
        require(!ok, "accepted ether");
        (ok,) = address(token).call("");
        require(!ok, "unexpected fallback");
        _eq(address(token).balance, 0);
    }

    function testFuzzTransferConservation(address recipient, uint256 rawAmount) public {
        uint256 amount = rawAmount % (SUPPLY + 1);
        if (recipient == address(0)) {
            vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
            token.transfer(recipient, amount);
            _eq(token.balanceOf(address(this)), SUPPLY);
            _eq(token.balanceOf(address(0)), 0);
            _eq(token.totalSupply(), SUPPLY);
            return;
        }
        require(token.transfer(recipient, amount));
        _eq(token.balanceOf(recipient), recipient == address(this) ? SUPPLY : amount);
        _eq(token.balanceOf(address(this)), recipient == address(this) ? SUPPLY : SUPPLY - amount);
        _eq(token.totalSupply(), SUPPLY);
    }

    function testFuzzTransferAboveBalance(uint256 rawExcess) public {
        uint256 amount = SUPPLY + 1 + rawExcess % (type(uint256).max - SUPPLY);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), SUPPLY, amount)
        );
        token.transfer(ALICE, amount);
        _eq(token.balanceOf(address(this)), SUPPLY);
        _eq(token.balanceOf(ALICE), 0);
    }

    function testFuzzDelegatedTransfer(uint256 rawApproval, uint256 rawAmount) public {
        uint256 approved = rawApproval % (SUPPLY + 1);
        uint256 amount = rawAmount % (approved + 1);
        token.approve(SPENDER, approved);
        vm.prank(SPENDER);
        require(token.transferFrom(address(this), ALICE, amount));
        _eq(token.allowance(address(this), SPENDER), approved - amount);
        _eq(token.balanceOf(ALICE), amount);
        _eq(token.balanceOf(address(this)), SUPPLY - amount);
        _eq(token.totalSupply(), SUPPLY);
    }

    /// @notice Compare mixed transfers and delegated transfers against a separate balance model.
    function testFuzzActionSequence(bytes32 seed) public {
        address[4] memory actors = [address(this), ALICE, BOB, SPENDER];
        uint256[4] memory balances = [SUPPLY, uint256(0), uint256(0), uint256(0)];
        for (uint256 i; i < 48; ++i) {
            seed = keccak256(abi.encode(seed, i));
            uint256 random = uint256(seed);
            uint256 from = random % 4;
            uint256 to = (random >> 8) % 4;
            uint256 amount = (random >> 16) % (balances[from] + 1);
            if (random & 1 == 0) {
                vm.prank(actors[from]);
                require(token.transfer(actors[to], amount));
            } else {
                uint256 spender = (random >> 12) % 4;
                vm.prank(actors[from]);
                require(token.approve(actors[spender], amount));
                vm.prank(actors[spender]);
                require(token.transferFrom(actors[from], actors[to], amount));
                _eq(token.allowance(actors[from], actors[spender]), 0);
            }
            balances[from] -= amount;
            balances[to] += amount;
            uint256 sum;
            for (uint256 j; j < 4; ++j) {
                _eq(token.balanceOf(actors[j]), balances[j]);
                sum += balances[j];
            }
            _eq(sum, SUPPLY);
            _eq(token.totalSupply(), SUPPLY);
        }
    }

    function _eq(uint256 actual, uint256 expected) private pure {
        require(actual == expected, "value mismatch");
    }
}
