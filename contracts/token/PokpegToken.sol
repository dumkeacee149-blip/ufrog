// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../pokpegs/Pokpeg.sol";
import {ERC20} from "solady/src/tokens/ERC20.sol";
import {Ownable} from "solady/src/auth/Ownable.sol";
import {IStartableToken} from "./IStartableToken.sol";

/// @title PokpegToken
/// @notice ERC20 token that syncs Pokpeg with balances, excluding the liquidity pool address.
/// - Mints Pokpegs on transfers from the pool
/// - Burns Pokpegs when sending to the pool or zero address
/// - Transfers Pokpegs 1:1 on user-to-user transfers
/// All operations use UNIT_PER_POKPEG (tokens per Pokpeg) to avoid excessive minting.
contract PokpegToken is Pokpeg, ERC20, Ownable, IStartableToken {
    error AddressCanNotReceivePokpeg();

    uint256 public constant UNIT_PER_POKPEG = 1e18; // tokens per Pokpeg
    uint256 public constant INITIAL_SUPPLY = 10_000e18; // initial supply to owner

    // max buy configuration
    uint256 constant MAX_BUY_PRECISION = 100000;
    uint256 constant _startMaxBuyCount =
        (INITIAL_SUPPLY * 1000) / MAX_BUY_PRECISION; // 1.0% of initial supply
    uint256 constant _addMaxBuyPercentPerSec = 10; // add 0.01%/second

    address immutable _notMintableAccount; // deployer cannot mint Pokpegs to prevent abuse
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

    modifier canReceivePokpegs(address addr) {
        if (!_canReceivePokpegs(addr)) revert AddressCanNotReceivePokpeg();
        _;
    }

    /// @notice Ensures the call is made only by the Uniswap v4 hook.
    modifier onlyHook() {
        require(msg.sender == hook, "only for hook");
        _;
    }

    function name() public pure override returns (string memory) {
        return "pokPEG";
    }

    function symbol() public pure override returns (string memory) {
        return "pokPEG";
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
    /// @dev Reacts to token transfers and syncs Pokpeg.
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

        // pool -> user: mint Pokpegs
        if (from == pool && to != address(0)) {
            // deployer will not have hooks to prevent the abuse
            if (_notMintableAccount == to) return;
            require(isStarted(), "not started");
            // max buy limit (grows over time)
            require(amount <= maxBuy(), "buy limit");
            _mintPokpegs(to, amount / UNIT_PER_POKPEG, random);
            return;
        }

        // determine how many Pokpegs to remove from sender
        uint256 from_max_allowed = balanceOf(from) / UNIT_PER_POKPEG;
        uint256 from_count = this.OwnerPokpegsCount(from);
        uint256 from_remove_cnount = from_count > from_max_allowed
            ? from_count - from_max_allowed
            : 0;

        // determine how many Pokpegs the receiver can accept
        uint256 to_max_allowed = balanceOf(to) / UNIT_PER_POKPEG;
        uint256 to_count = this.OwnerPokpegsCount(to);
        uint256 to_receive_allowed = to_count < to_max_allowed
            ? to_max_allowed - to_count
            : 0;

        // if no Pokpegs to move, do nothing
        if (from_remove_cnount == 0) return;

        // if receiver cannot receive Pokpegs
        if (!_canReceivePokpegs(to)) {
            to_receive_allowed = 0;
        }

        // user -> user: move Pokpegs
        uint256 move_qty = from_remove_cnount < to_receive_allowed
            ? from_remove_cnount
            : to_receive_allowed;
        if (move_qty > 0) _movePokpegs(from, to, move_qty);

        // burn remaining Pokpegs from sender
        _burnPokpegs(from, from_remove_cnount - move_qty);
    }

    function _mintPokpegs(
        address user,
        uint256 qty,
        Random memory random
    ) internal {
        for (uint256 i = 0; i < qty; i++) {
            _mintPokpeg(user, random);
        }
    }

    function _burnPokpegs(address user, uint256 qty) internal {
        for (uint256 i = 0; i < qty; i++) {
            uint count = this.OwnerPokpegsCount(user);
            if (count == 0) break; // nothing to burn
            uint lastIdx = count - 1;
            uint pokpegId = this.OwnerPokpeg(user, lastIdx).id;
            _burnPokpeg(user, pokpegId);
        }
    }

    function _movePokpegs(
        address from,
        address to,
        uint256 qty
    ) internal canReceivePokpegs(to) {
        for (uint256 i = 0; i < qty; i++) {
            uint count = this.OwnerPokpegsCount(from);
            if (count == 0) break; // nothing to move
            uint lastIdx = count - 1;
            uint pokpegId = this.OwnerPokpeg(from, lastIdx).id;
            _transferPokpeg(from, to, pokpegId);
        }
    }

    function _canReceivePokpegs(address addr) internal view returns (bool) {
        return addr != pool && addr != address(0);
    }

    function _afterPokpegTransferred(
        address from,
        address to,
        uint pokpegId
    ) internal override {
        _transfer(from, to, UNIT_PER_POKPEG);
    }

    function _afterPokpegsListTransferred(
        address from,
        address to,
        uint[] calldata pokpegIds
    ) internal override {
        _transfer(from, to, UNIT_PER_POKPEG * pokpegIds.length);
    }
}
