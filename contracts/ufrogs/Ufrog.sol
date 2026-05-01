// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./IUfrog.sol";
import "../svg_generation/UfrogMetadata.sol";
import "../svg_generation/IImageParams.sol";
import "../library/RandomLib.sol";
import "../library/IRandomSeedProvider.sol";

/// @dev Allows creating and storing Ufrogs by owner address.
/// @notice Ufrog is a set of data that defines the token appearance.
/// @notice To save storage, Ufrog is stored as an encoded uint256 (non-zero).
/// @notice A list of Ufrog holders is maintained.
/// Each Ufrog has a unique non-zero ID.
/// By ID you can get the encoded Ufrog and decode it into UfrogMetadata.
contract Ufrog is IUfrog {
    using RandomLibrary for Random;

    // all Ufrogs
    mapping(uint ufrogId => uint256 seed) _ufrogs; // encoded Ufrogs by ID

    // Ufrogs for each owner
    mapping(address owner => uint) _counts; // Ufrog count per owner
    mapping(address owner => mapping(uint index => uint256 ufrogId)) _ownedUfrogs; // Ufrog by owner index
    mapping(address owner => mapping(uint ufrogId => uint index)) _ownedUfrogsIndexes; // Ufrog indices by ID
    mapping(address owner => mapping(uint ufrogId => bool isOwn)) _owns; // ownership by Ufrog ID

    // Ufrog holders list
    mapping(uint index => address user) _holderList;
    mapping(address user => uint index) _holderListNumbers; // holder number in list (0 means not a holder)

    uint _ufrogsTotalCount; // total Ufrog count
    uint _holdersCount; // total holder count
    IRandomSeedProvider public randomSeedProvider; // random seed provider

    /// @dev Image parameters provider (element counts and palette sizes).
    IImageParams public imageParams;

    /// @dev Inserts an existing Ufrog (by ufrogId) into the owner's list.
    /// @notice Seed must already exist in _ufrogs[ufrogId].
    function _insertExistingUfrogToOwner(address owner, uint ufrogId) internal {
        // add to owner's list
        _ownedUfrogs[owner][_counts[owner]] = ufrogId;
        _ownedUfrogsIndexes[owner][ufrogId] = _counts[owner];
        _counts[owner]++;
        _owns[owner][ufrogId] = true;

        // add owner to holder list if not present
        if (!IsHolder(owner)) {
            _holderList[_holdersCount] = owner;
            _holderListNumbers[owner] = ++_holdersCount;
        }
    }

    /// @dev Removes Ufrog from owner's list (but does NOT delete the seed).
    function _removeUfrogFromOwner(address owner, uint ufrogId) internal {
        // index of the removed item
        uint idx = _ownedUfrogsIndexes[owner][ufrogId];
        uint lastIdx = _counts[owner] - 1;

        if (idx != lastIdx) {
            // swap-with-last to keep list compact
            uint256 lastId = _ownedUfrogs[owner][lastIdx];
            _ownedUfrogs[owner][idx] = lastId;
            _ownedUfrogsIndexes[owner][lastId] = idx;
        }

        // clear last slot and indices
        delete _ownedUfrogs[owner][lastIdx];
        delete _ownedUfrogsIndexes[owner][ufrogId];

        _counts[owner]--;
        _owns[owner][ufrogId] = false;

        // remove owner from holder list if they own none
        if (_counts[owner] == 0 && IsHolder(owner)) {
            _removeHolder(owner);
        }
    }

    /// @dev Restricts function to the Ufrog owner.
    modifier onlyUfrogOwner(uint ufrogId) {
        if (!_owns[msg.sender][ufrogId]) revert NotUfrogOwner();
        _;
    }
    /// @dev Ensures Ufrog index is within bounds.
    modifier onlyUfrogIndex(address owner, uint index) {
        if (index >= _counts[owner]) revert UfrogIndexOutOfRange();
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

    function UfrogsTotalCount() external view returns (uint) {
        return _ufrogsTotalCount;
    }

    function HoldersCount() external view returns (uint) {
        return _holdersCount;
    }

    function OwnerUfrogsCount(address owner) public view returns (uint) {
        return _counts[owner];
    }

    function OwnerUfrog(
        address owner,
        uint index
    ) external view returns (UfrogSeedData memory) {
        if (index >= _counts[owner]) revert UfrogIndexOutOfRange();
        uint256 id = _ownedUfrogs[owner][index];
        return UfrogSeedData({id: id, seed: _ufrogs[id]});
    }

    function OwnerUfrogIndex(
        address owner,
        uint ufrogId
    ) external view returns (uint index) {
        if (!_owns[owner][ufrogId]) revert NotUfrogOwner();
        return _ownedUfrogsIndexes[owner][ufrogId];
    }

    function OwnerOwns(
        address owner,
        uint ufrogId
    ) external view returns (bool) {
        return _owns[owner][ufrogId];
    }

    function Holder(uint index) external view returns (address) {
        return _holderList[index];
    }

    function HolderNumber(address owner) external view returns (uint) {
        return _holderListNumbers[owner];
    }

    /// @notice returns a page of ufrog IDs and seeds for a given owner
    /// @param owner owner address
    /// @param page zero-based page index
    /// @param pageSize number of items per page
    function OwnerUfrogsPage(
        address owner,
        uint page,
        uint pageSize
    ) external view override returns (UfrogSeedData[] memory ufrogs) {
        uint count = _counts[owner];
        if (pageSize == 0) return new UfrogSeedData[](0);

        uint start = page * pageSize;
        if (start >= count) return new UfrogSeedData[](0);

        uint end = start + pageSize;
        if (end > count) end = count;

        uint len = end - start;
        ufrogs = new UfrogSeedData[](len);
        for (uint i = 0; i < len; i++) {
            uint idx = start + i;
            uint256 inscId = _ownedUfrogs[owner][idx];
            ufrogs[i] = UfrogSeedData({id: inscId, seed: _ufrogs[inscId]});
        }
    }

    /// @dev Reorders owner's Ufrog: ufrogId goes to newIndex, others shift.
    function ReorderUfrog(
        address owner,
        uint ufrogId,
        uint newIndex
    ) external override onlyUfrogOwner(ufrogId) onlyUfrogIndex(owner, newIndex) {
        uint currentIndex = _ownedUfrogsIndexes[owner][ufrogId];
        if (newIndex == currentIndex) return;

        // take out element
        uint256 id = _ownedUfrogs[owner][currentIndex];

        // shift based on direction
        if (newIndex < currentIndex) {
            // shift right: [newIndex .. currentIndex-1] -> +1
            for (uint i = currentIndex; i > newIndex; i--) {
                _ownedUfrogs[owner][i] = _ownedUfrogs[owner][i - 1];
                _ownedUfrogsIndexes[owner][_ownedUfrogs[owner][i]] = i;
            }
        } else {
            // newIndex > currentIndex: shift left: [currentIndex+1 .. newIndex] -> -1
            for (uint i = currentIndex; i < newIndex; i++) {
                _ownedUfrogs[owner][i] = _ownedUfrogs[owner][i + 1];
                _ownedUfrogsIndexes[owner][_ownedUfrogs[owner][i]] = i;
            }
        }

        // place element into new slot
        _ownedUfrogs[owner][newIndex] = id;
        _ownedUfrogsIndexes[owner][id] = newIndex;
    }

    /// @dev Swaps ufrogId with the element at newIndex without shifting (gas-optimized).
    function ReorderUfrogPair(
        address owner,
        uint ufrogId,
        uint newIndex
    ) external override onlyUfrogOwner(ufrogId) onlyUfrogIndex(owner, newIndex) {
        uint currentIndex = _ownedUfrogsIndexes[owner][ufrogId];
        if (newIndex == currentIndex) return;

        uint256 otherId = _ownedUfrogs[owner][newIndex];

        // swap in array
        _ownedUfrogs[owner][newIndex] = ufrogId;
        _ownedUfrogs[owner][currentIndex] = otherId;

        // update indices
        _ownedUfrogsIndexes[owner][ufrogId] = newIndex;
        _ownedUfrogsIndexes[owner][otherId] = currentIndex;
    }

    /// @notice Creates a new Ufrog for the owner.
    /// @param owner Owner address
    /// @param seed Encoded Ufrog value
    function _mintUfrog(address owner, uint256 seed) internal {
        UfrogSeedData memory seedData = _createUfrog(owner, seed);
        emit OnUfrogMinted(owner, seedData.id);
    }

    /// @notice Creates a new Ufrog for the owner.
    /// @param owner Owner address
    function _mintUfrog(address owner, Random memory random) internal {
        _mintUfrog(owner, _nextUfrog(random));
    }

    function _createUfrog(
        address owner,
        uint256 seed
    ) private returns (UfrogSeedData memory seedData) {
        uint ufrogId = ++_ufrogsTotalCount;
        _ufrogs[ufrogId] = seed;
        _insertExistingUfrogToOwner(owner, ufrogId);
        return UfrogSeedData({id: ufrogId, seed: seed});
    }

    /// @notice Generates a random Ufrog.
    /// @param random Generator state struct
    function _nextUfrog(
        Random memory random
    ) internal view returns (uint256 seed) {
        // get aggregated parameters (element counts and palette sizes)
        ImageParams memory p = imageParams.getImageParams();

        UfrogMetadata memory s;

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
        seed = UfrogMetadataLibrary.encode(s);
        return seed;
    }

    /// @notice Removes a Ufrog from the owner.
    /// @param owner Owner address
    /// @param ufrogId Ufrog ID
    function _burnUfrog(
        address owner,
        uint ufrogId
    ) internal returns (uint256 seed) {
        uint256 deletedSeed = _deleteUfrog(owner, ufrogId);
        emit OnUfrogBurned(owner, ufrogId);
        return deletedSeed;
    }

    function _deleteUfrog(
        address owner,
        uint ufrogId
    ) internal returns (uint256 seed) {
        // remove ownership and delete from owner's list
        _removeUfrogFromOwner(owner, ufrogId);

        // delete seed
        seed = _ufrogs[ufrogId];
        delete _ufrogs[ufrogId];

        return seed;
    }

    /// @notice Transfers a Ufrog from one owner to another.
    /// @param from Sender address
    /// @param to Recipient address
    /// @param ufrogId Ufrog ID
    function _transferUfrog(address from, address to, uint ufrogId) internal {
        // remove ufrogId from sender list, keep seed
        _removeUfrogFromOwner(from, ufrogId);
        // insert same ufrogId into receiver list (ID preserved)
        _insertExistingUfrogToOwner(to, ufrogId);
        emit OnUfrogTransfer(from, to, ufrogId);
    }

    /// @notice Removes holder from the holder list.
    /// @param owner Owner address
    function _removeHolder(address owner) internal {
        delete _holderList[_holderListNumbers[owner]];
        delete _holderListNumbers[owner];
        _holdersCount--;
    }

    function transferUfrog(
        address to,
        uint ufrogId
    ) external override onlyUfrogOwner(ufrogId) {
        _transferUfrog(msg.sender, to, ufrogId);
        _afterUfrogTransferred(msg.sender, to, ufrogId);
    }

    function transferUfrogsList(
        address to,
        uint[] calldata ufrogIds
    ) external override {
        uint len = ufrogIds.length;
        if (len == 0) return;

        for (uint i = 0; i < len; ++i) {
            if (!_owns[msg.sender][ufrogIds[i]]) revert NotUfrogOwner();
            _transferUfrog(msg.sender, to, ufrogIds[i]);
        }

        _afterUfrogsListTransferred(msg.sender, to, ufrogIds);
    }

    function _afterUfrogTransferred(
        address from,
        address to,
        uint ufrogId
    ) internal virtual {}

    function _afterUfrogsListTransferred(
        address from,
        address to,
        uint[] calldata ufrogIds
    ) internal virtual {}
}
