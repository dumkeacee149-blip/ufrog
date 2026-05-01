// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../ufrogs/Ufrog.sol";
import {ERC20} from "solady/src/tokens/ERC20.sol";
import {Ownable} from "solady/src/auth/Ownable.sol";
import {IStartableToken} from "./IStartableToken.sol";

/// @title UfrogToken
/// @notice ERC20 token that syncs Ufrog with balances, excluding the liquidity pool address.
/// - Mints Ufrogs on transfers from the pool
/// - Burns Ufrogs when sending to the pool or zero address
/// - Transfers Ufrogs 1:1 on user-to-user transfers
/// All operations use UNIT_PER_UFROG (tokens per Ufrog) to avoid excessive minting.
contract UfrogToken is Ufrog, ERC20, Ownable, IStartableToken {
    error AddressCanNotReceiveUfrog();

    uint256 public constant UNIT_PER_UFROG = 1e18; // tokens per Ufrog
    uint256 public constant INITIAL_SUPPLY = 10_000e18; // initial supply to owner

    // max buy configuration
    uint256 constant MAX_BUY_PRECISION = 100000;
    uint256 constant _startMaxBuyCount =
        (INITIAL_SUPPLY * 1000) / MAX_BUY_PRECISION; // 1.0% of initial supply
    uint256 constant _addMaxBuyPercentPerSec = 10; // add 0.01%/second

    address immutable _notMintableAccount; // deployer cannot mint Ufrogs to prevent abuse
    uint256 _startTime;
    address public hook;

    // settings
    address public pool; // excluded address (liquidity pool)

    // constructors
    constructor(address owner_) {
        _initializeOwner(owner_);
        _mint(owner_, INITIAL_SUPPLY);
        _notMintableAccount = owner_;
    }

    modifier canReceiveUfrogs(address addr) {
        if (!_canReceiveUfrogs(addr)) revert AddressCanNotReceiveUfrog();
        _;
    }

    /// @notice Ensures the call is made only by the Uniswap v4 hook.
    modifier onlyHook() {
        require(msg.sender == hook, "only for hook");
        _;
    }

    function name() public pure override returns (string memory) {
        return "uFROG";
    }

    function symbol() public pure override returns (string memory) {
        return "uFROG";
    }

    /// @notice Sets the liquidity pool address and enables buying.
    function start(address newPool) external onlyHook {
        pool = newPool;
        _startTime = block.timestamp;
    }

    function isStarted() public view returns (bool) {
        return pool != address(0);
    }

    function maxBuy() public view returns (uint256) {
        if (!isStarted()) return 0;
        uint256 count = _startMaxBuyCount +
            (INITIAL_SUPPLY *
                (block.timestamp - _startTime) *
                _addMaxBuyPercentPerSec) /
            MAX_BUY_PRECISION;
        if (count > INITIAL_SUPPLY) count = INITIAL_SUPPLY;
        return count;
    }

    /// @notice Sets the Uniswap v4 hook address.
    function setHook(address newHook) external onlyOwner {
        hook = newHook;
    }

    /// @dev Sets the image parameters provider.
    /// @param imageParamsProvider Contract implementing IImageParams
    function setImageParamsProvider(
        address imageParamsProvider
    ) public onlyOwner {
        _setImageParamsProvider(imageParamsProvider);
    }

    /// @dev Sets the random seed provider.
    /// @param randomSeedProvider Contract implementing IRandomSeed
    function setRandomSeedProvider(
        address randomSeedProvider
    ) public onlyOwner {
        _setRandomSeedProvider(randomSeedProvider);
    }

    // methods
    /// @dev Reacts to token transfers and syncs Ufrog.
    function _afterTokenTransfer(
        address from,
        address to,
        uint256 amount
    ) internal override {
        super._afterTokenTransfer(from, to, amount);
        if (pool == address(0)) return;
        _onTokenTransfer(from, to, amount, createRandom());
    }

    // ----- internals -----
    function _onTokenTransfer(
        address from,
        address to,
        uint256 amount,
        Random memory random
    ) internal {
        // If pool is not set yet, do not sync (e.g. during initial mint).
        if (pool == address(0)) return;

        // pool -> user: mint Ufrogs
        if (from == pool && to != address(0)) {
            // deployer will not have hooks to prevent the abuse
            if (_notMintableAccount == to) return;
            require(isStarted(), "not started");
            // max buy limit (grows over time)
            require(amount <= maxBuy(), "buy limit");
            _mintUfrogs(to, amount / UNIT_PER_UFROG, random);
            return;
        }

        // determine how many Ufrogs to remove from sender
        uint256 from_max_allowed = balanceOf(from) / UNIT_PER_UFROG;
        uint256 from_count = this.OwnerUfrogsCount(from);
        uint256 from_remove_cnount = from_count > from_max_allowed
            ? from_count - from_max_allowed
            : 0;

        // determine how many Ufrogs the receiver can accept
        uint256 to_max_allowed = balanceOf(to) / UNIT_PER_UFROG;
        uint256 to_count = this.OwnerUfrogsCount(to);
        uint256 to_receive_allowed = to_count < to_max_allowed
            ? to_max_allowed - to_count
            : 0;

        // if no Ufrogs to move, do nothing
        if (from_remove_cnount == 0) return;

        // if receiver cannot receive Ufrogs
        if (!_canReceiveUfrogs(to)) {
            to_receive_allowed = 0;
        }

        // user -> user: move Ufrogs
        uint256 move_qty = from_remove_cnount < to_receive_allowed
            ? from_remove_cnount
            : to_receive_allowed;
        if (move_qty > 0) _moveUfrogs(from, to, move_qty);

        // burn remaining Ufrogs from sender
        _burnUfrogs(from, from_remove_cnount - move_qty);
    }

    function _mintUfrogs(
        address user,
        uint256 qty,
        Random memory random
    ) internal {
        for (uint256 i = 0; i < qty; i++) {
            _mintUfrog(user, random);
        }
    }

    function _burnUfrogs(address user, uint256 qty) internal {
        for (uint256 i = 0; i < qty; i++) {
            uint count = this.OwnerUfrogsCount(user);
            if (count == 0) break; // nothing to burn
            uint lastIdx = count - 1;
            uint ufrogId = this.OwnerUfrog(user, lastIdx).id;
            _burnUfrog(user, ufrogId);
        }
    }

    function _moveUfrogs(
        address from,
        address to,
        uint256 qty
    ) internal canReceiveUfrogs(to) {
        for (uint256 i = 0; i < qty; i++) {
            uint count = this.OwnerUfrogsCount(from);
            if (count == 0) break; // nothing to move
            uint lastIdx = count - 1;
            uint ufrogId = this.OwnerUfrog(from, lastIdx).id;
            _transferUfrog(from, to, ufrogId);
        }
    }

    function _canReceiveUfrogs(address addr) internal view returns (bool) {
        return addr != pool && addr != address(0);
    }

    function _afterUfrogTransferred(
        address from,
        address to,
        uint ufrogId
    ) internal override {
        _transfer(from, to, UNIT_PER_UFROG);
    }

    function _afterUfrogsListTransferred(
        address from,
        address to,
        uint[] calldata ufrogIds
    ) internal override {
        _transfer(from, to, UNIT_PER_UFROG * ufrogIds.length);
    }
}
