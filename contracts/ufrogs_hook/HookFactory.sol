// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title HookFactory
/// @notice Minimal Create2 factory used to deploy Uniswap v4 hooks at addresses
///         whose low bits encode the required hook flag layout.
///         Inlined replacement for the external `tokensk/uniswap` Create2Factory
///         so we don't have to depend on that package.
contract HookFactory {
    event Deployed(address deployed, bytes32 salt);

    function deploy(bytes32 salt, bytes memory initCode) external returns (address deployed) {
        // solhint-disable-next-line no-inline-assembly
        assembly {
            deployed := create2(0, add(initCode, 0x20), mload(initCode), salt)
        }
        require(deployed != address(0), "create2 failed");
        emit Deployed(deployed, salt);
    }
}
