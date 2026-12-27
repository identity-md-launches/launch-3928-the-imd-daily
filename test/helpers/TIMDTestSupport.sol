// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev Minimal cheatcode ABI, following the existing suite's dependency-free approach.
interface TIMDVm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function prank(address sender) external;
    function prank(address sender, address origin) external;
    function expectRevert(bytes calldata reason) external;
    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
}

abstract contract TIMDTestSupport {
    TIMDVm internal constant vm = TIMDVm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 internal constant SUPPLY = 1_000_000_000 * 10 ** 18;

    /// @dev Keeps in-range inputs intact, including exact boundaries, without discarding fuzz cases.
    function bound(uint256 value, uint256 minimum, uint256 maximum) internal pure returns (uint256) {
        require(minimum <= maximum, "invalid test bounds");
        if (value >= minimum && value <= maximum) return value;
        // The full uint256 range always returns above, so this width cannot overflow.
        return minimum + value % (maximum - minimum + 1);
    }

    function assertEq(uint256 actual, uint256 expected, string memory reason) internal pure {
        require(actual == expected, reason);
    }

    function assertBytesEq(bytes memory actual, bytes memory expected, string memory reason) internal pure {
        require(keccak256(actual) == keccak256(expected), reason);
    }
}
