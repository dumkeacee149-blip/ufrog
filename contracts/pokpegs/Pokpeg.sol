// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./IPokpeg.sol";
import "../svg_generation/PokpegMetadata.sol";
import "../svg_generation/IImageParams.sol";
import "../library/RandomLib.sol";
import "../library/IRandomSeedProvider.sol";

/// @dev Allows creating and storing Pokpegs by owner address.
/// @notice Pokpeg is a set of data that defines the token appearance.
/// @notice To save storage, Pokpeg is stored as an encoded uint256 (non-zero).
/// @notice A list of Pokpeg holders is maintained.
/// Each Pokpeg has a unique non-zero ID.
/// By ID you can get the encoded Pokpeg and decode it into PokpegMetadata.
contract Pokpeg is IPokpeg {
    using RandomLibrary for Random;

    // all Pokpegs
    mapping(uint pokpegId => uint256 seed) _pokpegs; // encoded Pokpegs by ID

    // Pokpegs for each owner
    mapping(address owner => uint) _counts; // Pokpeg count per owner
    mapping(address owner => mapping(uint index => uint256 pokpegId)) _ownedPokpegs; // Pokpeg by owner index
    mapping(address owner => mapping(uint pokpegId => uint index)) _ownedPokpegsIndexes; // Pokpeg indices by ID
    mapping(address owner => mapping(uint pokpegId => bool isOwn)) _owns; // ownership by Pokpeg ID

    // Pokpeg holders list
    mapping(uint index => address user) _holderList;
    mapping(address user => uint index) _holderListNumbers; // holder number in list (0 means not a holder)

    uint _pokpegsTotalCount; // total Pokpeg count
    uint _holdersCount; // total holder count
    IRandomSeedProvider public randomSeedProvider; // random seed provider

    /// @dev Image parameters provider (element counts and palette sizes).
    IImageParams public imageParams;

    /// @dev Inserts an existing Pokpeg (by pokpegId) into the owner's list.
    /// @notice Seed must already exist in _pokpegs[pokpegId].
    function _insertExistingPokpegToOwner(address owner, uint pokpegId) internal {
        // add to owner's list
        _ownedPokpegs[owner][_counts[owner]] = pokpegId;
        _ownedPokpegsIndexes[owner][pokpegId] = _counts[owner];
        _counts[owner]++;
        _owns[owner][pokpegId] = true;

        // add owner to holder list if not present
        if (!IsHolder(owner)) {
            _holderList[_holdersCount] = owner;
            _holderListNumbers[owner] = ++_holdersCount;
        }
    }

    /// @dev Removes Pokpeg from owner's list (but does NOT delete the seed).
    function _removePokpegFromOwner(address owner, uint pokpegId) internal {
        // index of the removed item
        uint idx = _ownedPokpegsIndexes[owner][pokpegId];
        uint lastIdx = _counts[owner] - 1;

        if (idx != lastIdx) {
            // swap-with-last to keep list compact
            uint256 lastId = _ownedPokpegs[owner][lastIdx];
            _ownedPokpegs[owner][idx] = lastId;
            _ownedPokpegsIndexes[owner][lastId] = idx;
        }

        // clear last slot and indices
        delete _ownedPokpegs[owner][lastIdx];
        delete _ownedPokpegsIndexes[owner][pokpegId];

        _counts[owner]--;
        _owns[owner][pokpegId] = false;

        // remove owner from holder list if they own none
        if (_counts[owner] == 0 && IsHolder(owner)) {
            _removeHolder(owner);
        }
    }

    /// @dev Restricts function to the Pokpeg owner.
    modifier onlyPokpegOwner(uint pokpegId) {
        if (!_owns[msg.sender][pokpegId]) revert NotPokpegOwner();
        _;
    }
    /// @dev Ensures Pokpeg index is within bounds.
    modifier onlyPokpegIndex(address owner, uint index) {
        if (index >= _counts[owner]) revert PokpegIndexOutOfRange();
        _;
    }

    /// @dev Sets the random seed provider.
    /// @param newRandomSeedProvider Contract implementing IRandomSeedProvider
    function _setRandomSeedProvider(address newRandomSeedProvider) internal {
        randomSeedProvider = IRandomSeedProvider(newRandomSeedProvider);
    }

    /// @dev Creates a random generator state struct.
    function createRandom() internal view returns (Random memory) {
        return Random(randomSeedProvider.randomSeed(), 0);
    }

    /// @dev Sets the image parameters provider.
    /// @param imageParamsProvider Contract implementing IImageParams
    function _setImageParamsProvider(address imageParamsProvider) internal {
        imageParams = IImageParams(imageParamsProvider);
    }

    /// @dev Returns true with probability prob% (0..100).
    function _chance(
        uint prob,
        Random memory random
    ) internal pure returns (bool) {
        return (random.next() % 100) < prob;
    }

    /// @dev Picks id in 1..count (0 if count == 0).
    function _pickId(
        uint count,
        Random memory random
    ) internal pure returns (uint8) {
        if (count == 0) return 0;
        return uint8((random.next() % count) + 1);
    }

    /// @dev Picks a color index in 0..(max-1).
    function _pickColor(
        uint8 max,
        Random memory random
    ) internal pure returns (uint8) {
        if (max == 0) return 0;
        return uint8(random.next() % max);
    }

    function IsHolder(address owner) public view returns (bool) {
        return _holderListNumbers[owner] > 0;
    }

    function PokpegsTotalCount() external view returns (uint) {
        return _pokpegsTotalCount;
    }

    function HoldersCount() external view returns (uint) {
        return _holdersCount;
    }

    function OwnerPokpegsCount(address owner) public view returns (uint) {
        return _counts[owner];
    }

    function OwnerPokpeg(
        address owner,
        uint index
    ) external view returns (PokpegSeedData memory) {
        if (index >= _counts[owner]) revert PokpegIndexOutOfRange();
        uint256 id = _ownedPokpegs[owner][index];
        return PokpegSeedData({id: id, seed: _pokpegs[id]});
    }

    function OwnerPokpegIndex(
        address owner,
        uint pokpegId
    ) external view returns (uint index) {
        if (!_owns[owner][pokpegId]) revert NotPokpegOwner();
        return _ownedPokpegsIndexes[owner][pokpegId];
    }

    function OwnerOwns(
        address owner,
        uint pokpegId
    ) external view returns (bool) {
        return _owns[owner][pokpegId];
    }

    function Holder(uint index) external view returns (address) {
        return _holderList[index];
    }

    function HolderNumber(address owner) external view returns (uint) {
        return _holderListNumbers[owner];
    }

    /// @notice returns a page of pokpeg IDs and seeds for a given owner
    /// @param owner owner address
    /// @param page zero-based page index
    /// @param pageSize number of items per page
    function OwnerPokpegsPage(
        address owner,
        uint page,
        uint pageSize
    ) external view override returns (PokpegSeedData[] memory pokpegs) {
        uint count = _counts[owner];
        if (pageSize == 0) return new PokpegSeedData[](0);

        uint start = page * pageSize;
        if (start >= count) return new PokpegSeedData[](0);

        uint end = start + pageSize;
        if (end > count) end = count;

        uint len = end - start;
        pokpegs = new PokpegSeedData[](len);
        for (uint i = 0; i < len; i++) {
            uint idx = start + i;
            uint256 inscId = _ownedPokpegs[owner][idx];
            pokpegs[i] = PokpegSeedData({id: inscId, seed: _pokpegs[inscId]});
        }
    }

    /// @dev Reorders owner's Pokpeg: pokpegId goes to newIndex, others shift.
    function ReorderPokpeg(
        address owner,
        uint pokpegId,
        uint newIndex
    ) external override onlyPokpegOwner(pokpegId) onlyPokpegIndex(owner, newIndex) {
        uint currentIndex = _ownedPokpegsIndexes[owner][pokpegId];
        if (newIndex == currentIndex) return;

        // take out element
        uint256 id = _ownedPokpegs[owner][currentIndex];

        // shift based on direction
        if (newIndex < currentIndex) {
            // shift right: [newIndex .. currentIndex-1] -> +1
            for (uint i = currentIndex; i > newIndex; i--) {
                _ownedPokpegs[owner][i] = _ownedPokpegs[owner][i - 1];
                _ownedPokpegsIndexes[owner][_ownedPokpegs[owner][i]] = i;
            }
        } else {
            // newIndex > currentIndex: shift left: [currentIndex+1 .. newIndex] -> -1
            for (uint i = currentIndex; i < newIndex; i++) {
                _ownedPokpegs[owner][i] = _ownedPokpegs[owner][i + 1];
                _ownedPokpegsIndexes[owner][_ownedPokpegs[owner][i]] = i;
            }
        }

        // place element into new slot
        _ownedPokpegs[owner][newIndex] = id;
        _ownedPokpegsIndexes[owner][id] = newIndex;
    }

    /// @dev Swaps pokpegId with the element at newIndex without shifting (gas-optimized).
    function ReorderPokpegPair(
        address owner,
        uint pokpegId,
        uint newIndex
    ) external override onlyPokpegOwner(pokpegId) onlyPokpegIndex(owner, newIndex) {
        uint currentIndex = _ownedPokpegsIndexes[owner][pokpegId];
        if (newIndex == currentIndex) return;

        uint256 otherId = _ownedPokpegs[owner][newIndex];

        // swap in array
        _ownedPokpegs[owner][newIndex] = pokpegId;
        _ownedPokpegs[owner][currentIndex] = otherId;

        // update indices
        _ownedPokpegsIndexes[owner][pokpegId] = newIndex;
        _ownedPokpegsIndexes[owner][otherId] = currentIndex;
    }

    /// @notice Creates a new Pokpeg for the owner.
    /// @param owner Owner address
    /// @param seed Encoded Pokpeg value
    function _mintPokpeg(address owner, uint256 seed) internal {
        PokpegSeedData memory seedData = _createPokpeg(owner, seed);
        emit OnPokpegMinted(owner, seedData.id);
    }

    /// @notice Creates a new Pokpeg for the owner.
    /// @param owner Owner address
    function _mintPokpeg(address owner, Random memory random) internal {
        _mintPokpeg(owner, _nextPokpeg(random));
    }

    function _createPokpeg(
        address owner,
        uint256 seed
    ) private returns (PokpegSeedData memory seedData) {
        uint pokpegId = ++_pokpegsTotalCount;
        _pokpegs[pokpegId] = seed;
        _insertExistingPokpegToOwner(owner, pokpegId);
        return PokpegSeedData({id: pokpegId, seed: seed});
    }

    /// @notice Generates a random Pokpeg.
    /// @param random Generator state struct
    function _nextPokpeg(
        Random memory random
    ) internal view returns (uint256 seed) {
        // get aggregated parameters (element counts and palette sizes)
        ImageParams memory p = imageParams.getImageParams();

        PokpegMetadata memory s;

        // background (100%) — index in 0..backgroundColorsCount-1
        s.backGroundColor = p.backgroundColorsCount == 0
            ? 0
            : uint8(random.next() % p.backgroundColorsCount);

        // horn (20%)
        if (_chance(20, random)) {
            s.horn = _pickId(p.hornCount, random);
            if (s.horn > 0) {
                s.hornColor = _pickColor(p.colorsCount, random);
            }
        }

        // accessories (30%)
        if (_chance(30, random)) {
            s.accessories = _pickId(p.accessoriesCount, random);
            if (s.accessories > 0) {
                s.accessoriesColor = _pickColor(p.colorsCount, random);
            }
        }

        // hair (80%)
        if (_chance(80, random)) {
            s.hair = _pickId(p.hairCount, random);
            if (s.hair > 0) {
                s.hairColor = _pickColor(p.colorsCount, random);
            }
        }

        // wings (30%) — use body color, no separate color
        if (_chance(30, random)) {
            s.wings = _pickId(p.wingsCount, random);
        }

        // tail (80%)
        if (_chance(80, random)) {
            s.tail = _pickId(p.tailCount, random);
            if (s.tail > 0) {
                s.tailColor = _pickColor(p.colorsCount, random);
            }
        }

        // front legs (100%)
        s.legsFront = _pickId(p.legsFrontCount, random);

        // back legs (100%)
        s.legsBack = _pickId(p.legsBackCount, random);

        // eyes (100%)
        s.eyes = _pickId(p.eyesCount, random);
        if (s.eyes > 0) {
            s.eyesColor = _pickColor(p.colorsCount, random);
        }

        // body (100%)
        s.body = _pickId(p.bodyCount, random);
        if (s.body > 0) {
            s.bodyColor = _pickColor(p.colorsCount, random);
        }

        // ground (100%)
        s.ground = _pickId(p.groundCount, random);
        if (s.ground > 0) {
            s.groundColor = _pickColor(p.colorsCount, random);
        }

        // encode struct into uint256
        seed = PokpegMetadataLibrary.encode(s);
        return seed;
    }

    /// @notice Removes a Pokpeg from the owner.
    /// @param owner Owner address
    /// @param pokpegId Pokpeg ID
    function _burnPokpeg(
        address owner,
        uint pokpegId
    ) internal returns (uint256 seed) {
        uint256 deletedSeed = _deletePokpeg(owner, pokpegId);
        emit OnPokpegBurned(owner, pokpegId);
        return deletedSeed;
    }

    function _deletePokpeg(
        address owner,
        uint pokpegId
    ) internal returns (uint256 seed) {
        // remove ownership and delete from owner's list
        _removePokpegFromOwner(owner, pokpegId);

        // delete seed
        seed = _pokpegs[pokpegId];
        delete _pokpegs[pokpegId];

        return seed;
    }

    /// @notice Transfers a Pokpeg from one owner to another.
    /// @param from Sender address
    /// @param to Recipient address
    /// @param pokpegId Pokpeg ID
    function _transferPokpeg(address from, address to, uint pokpegId) internal {
        // remove pokpegId from sender list, keep seed
        _removePokpegFromOwner(from, pokpegId);
        // insert same pokpegId into receiver list (ID preserved)
        _insertExistingPokpegToOwner(to, pokpegId);
        emit OnPokpegTransfer(from, to, pokpegId);
    }

    /// @notice Removes holder from the holder list.
    /// @param owner Owner address
    function _removeHolder(address owner) internal {
        delete _holderList[_holderListNumbers[owner]];
        delete _holderListNumbers[owner];
        _holdersCount--;
    }

    function transferPokpeg(
        address to,
        uint pokpegId
    ) external override onlyPokpegOwner(pokpegId) {
        _transferPokpeg(msg.sender, to, pokpegId);
        _afterPokpegTransferred(msg.sender, to, pokpegId);
    }

    function transferPokpegsList(
        address to,
        uint[] calldata pokpegIds
    ) external override {
        uint len = pokpegIds.length;
        if (len == 0) return;

        for (uint i = 0; i < len; ++i) {
            if (!_owns[msg.sender][pokpegIds[i]]) revert NotPokpegOwner();
            _transferPokpeg(msg.sender, to, pokpegIds[i]);
        }

        _afterPokpegsListTransferred(msg.sender, to, pokpegIds);
    }

    function _afterPokpegTransferred(
        address from,
        address to,
        uint pokpegId
    ) internal virtual {}

    function _afterPokpegsListTransferred(
        address from,
        address to,
        uint[] calldata pokpegIds
    ) internal virtual {}
}
