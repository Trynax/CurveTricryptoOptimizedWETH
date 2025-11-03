// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {CurveTricryptoMathLib} from "./CurveTricryptoMathLib.sol";
import {ERC20} from "solady/tokens/ERC20.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";

/**
 * @title CurveTricryptoImplementation
 * @author Trynax
 * @notice Curve V2 Tricrypto Pool Implementation in Solidity based on the curve.fi original contracts.
 */
contract CurveTricryptoImplementation is ERC20 {

    error CurveTricryptoImplementation__InvalidCoinIndex();
    error CurveTricryptoImplementation__ZeroAmount();
    error CurveTricryptoImplementation__SlippageTooHigh();
    error CurveTricryptoImplementation__CantSwapSameCoin();
    error CurveTricryptoImplementation__NoLiquidity();

    uint256 constant N_COINS = 3;
    uint256 constant PRECISION = 1e18;

    uint256 public a;
    uint256 public gamma;
    uint256 public d;

    address[N_COINS] public coins;
    uint256[N_COINS] public balances;
    uint256[N_COINS-1] public priceScale; 
    uint256[N_COINS-1] public priceOracle;
    uint256[N_COINS] public precisions; 


    event TokenExchange(
        address indexed buyer,
        uint256 soldId,
        uint256 tokensSold,
        uint256 boughtId,
        uint256 tokensBought
    );

    constructor(
        address[N_COINS] memory _coins,
        uint256 _a,
        uint256 _gamma,
        uint256[N_COINS-1] memory _priceScale
    ) {
        coins = _coins;
        a = _a;
        gamma = _gamma;
        priceScale = _priceScale;
        
        precisions[0] = 10**18;
        precisions[1] = 10**18;
        precisions[2] = 10**18;
    }

    function name() public pure override returns (string memory) {
        return "Curve Tricrypto LP Token";
    }

    function symbol() public pure override returns (string memory) {
        return "crvTRI";
    }

    /**
     * @notice Swap one token for another
     * @param i Index of input token
     * @param j Index of output token
     * @param dx Amount of input token
     * @param minDy Minimum amount of output token (slippage protection)
     * @return dy Amount of output token received
     */
    function exchange(
        uint256 i,
        uint256 j,
        uint256 dx,
        uint256 minDy
    ) external returns (uint256 dy) {
        if (i >= N_COINS || j >= N_COINS) revert CurveTricryptoImplementation__InvalidCoinIndex();
        if (dx == 0) revert CurveTricryptoImplementation__ZeroAmount();
        if (i == j) revert CurveTricryptoImplementation__CantSwapSameCoin();

        SafeTransferLib.safeTransferFrom(coins[i], msg.sender, address(this), dx);
        
        balances[i] += dx;

        uint256 ann = a * (N_COINS ** N_COINS);

        uint256[N_COINS] memory xp;
        xp[0] = balances[0] * precisions[0];
        for (uint256 k = 1; k < N_COINS; k++) {
            xp[k] = (balances[k] * priceScale[k - 1] * precisions[k]) / PRECISION;
        }

        (uint256 yOut, ) = CurveTricryptoMathLib.getY(ann, gamma, xp, d, j);

        dy = xp[j] > yOut ? xp[j] - yOut : 0;

        if (j > 0) {
            dy = (dy * PRECISION) / priceScale[j - 1];
        }
        dy = dy / precisions[j];

        uint256 fee = (dy * 4) / 10000;
        dy -= fee;

        balances[j] -= dy;
        d = CurveTricryptoMathLib.newtonD(ann, gamma, xp, 0);

        if (dy < minDy) revert CurveTricryptoImplementation__SlippageTooHigh();
        
        SafeTransferLib.safeTransfer(coins[j], msg.sender, dy);
        
        emit TokenExchange(msg.sender, i, dx, j, dy);
        
        return dy;
    }


    // Simplified add_liquidity implementation (core logic)
    /**
     * @notice Deposit tokens into the pool and receive LP tokens
     * @param amounts Array of token amounts to deposit [coin0, coin1, coin2]
     * @param minMintAmount Minimum LP tokens to receive (slippage protection)
     * @return minted The amount of LP tokens minted to the user
     */
    function addLiquidity(
        uint256[N_COINS] memory amounts,
        uint256 minMintAmount
    ) external returns (uint256 minted) {
        uint256 totalAdded = amounts[0] + amounts[1] + amounts[2];
        if (totalAdded == 0) revert CurveTricryptoImplementation__NoLiquidity();

        for (uint256 i = 0; i < N_COINS; i++) {
            if (amounts[i] > 0) {
                SafeTransferLib.safeTransferFrom(coins[i], msg.sender, address(this), amounts[i]);
            }
        }

        uint256[N_COINS] memory xpOld;
        xpOld[0] = balances[0] * precisions[0];
        for (uint256 k = 1; k < N_COINS; k++) {
            xpOld[k] = (balances[k] * priceScale[k - 1] * precisions[k]) / PRECISION;
        }

        for (uint256 i = 0; i < N_COINS; i++) {
            balances[i] += amounts[i];
        }

        uint256[N_COINS] memory xp;
        xp[0] = balances[0] * precisions[0];
        for (uint256 k = 1; k < N_COINS; k++) {
            xp[k] = (balances[k] * priceScale[k - 1] * precisions[k]) / PRECISION;
        }

        uint256 ann = a * (N_COINS ** N_COINS);

        uint256 oldD = d;
        uint256 newD = CurveTricryptoMathLib.newtonD(ann, gamma, xp, 0);

        if (oldD == 0) {
            minted = newD;
        } else {
            uint256 supply = totalSupply();
            minted = (supply * newD) / oldD;
            minted = minted > supply ? minted - supply : 0;
        }

        if (minted < minMintAmount) revert CurveTricryptoImplementation__SlippageTooHigh();

        d = newD;
        _mint(msg.sender, minted);

        return minted;
    }
}



