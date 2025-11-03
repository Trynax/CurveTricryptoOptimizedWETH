// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

library CurveTricryptoMathLib {
    
    uint256 constant N_COINS = 3;
    uint256 constant PRECISION = 1e18;
    uint256 constant A_MULTIPLIER = 10000;

    uint256 constant MIN_GAMMA = 1e10;         
    uint256 constant MAX_GAMMA = 5 * 1e16;      
    uint256 constant MIN_A = (N_COINS ** N_COINS * A_MULTIPLIER) / 100;  // 27,000
    uint256 constant MAX_A = N_COINS ** N_COINS * A_MULTIPLIER * 1000;   // 270,000,000
     
    // D (invariant) bounds
    uint256 constant MIN_D = 1e17;              
    uint256 constant MAX_D = 1e15 * 1e18;       
    
    
    uint256 constant MIN_BALANCE_FRACTION = 1e16;  
    uint256 constant MAX_BALANCE_FRACTION = 1e20; 
    
    error CurveTricryptoMathLib__NewtonDidNotConverge();
    error CurveTricryptoMathLib__UnsafeValueA();
    error CurveTricryptoMathLib__UnsafeValueGamma();
    error CurveTricryptoMathLib__UnsafeValueD();
    error CurveTricryptoMathLib__UnsafeValueX();
    error CurveTricryptoMathLib__EmptyPool();
    error CurveTricryptoMathLib__UnsafeFraction();
    
    /**
     * @notice Calculate integer square root using Babylonian method
     * @param x The number to find the square root of
     * @return The integer square root of x
     */
    function isqrt(uint256 x) internal pure returns (uint256) {
        if (x == 0) return 0;
        uint256 z = (x + 1) / 2;
        uint256 y = x;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
        return y;
    }
    
    /**
     * @notice Calculate integer cube root using Newton's method
     * @param x The number to find the cube root of
     * @return The integer cube root of x
     */
    function cbrt(uint256 x) internal pure returns (uint256) {
        if (x == 0) return 0;
        uint256 z = x;
        uint256 y = z / 3 + 1;
        while (y < z) {
            z = y;
            y = (x / (y * y) + 2 * y) / 3;
        }
        return z;
    }
    
    /**
     * @notice Calculate absolute value for signed integers
     * @param x The signed integer
     * @return The absolute value of x
     */
    function abs(int256 x) internal pure returns (int256) {
        return x >= 0 ? x : -x;
    }
    
    /**
     * @notice Calculate D invariant using Newton's method
     * @param ann Amplification coefficient multiplied by N^N (A * 27 for tricrypto)
     * @param gamma Concentration parameter controlling price curve shape
     * @param xUnsorted Array of scaled token balances [x0, x1, x2]
     * @param k0Prev Previous K0 value for warm start (0 for cold start)
     * @return D The calculated invariant value
     */
    function newtonD(
        uint256 ann,
        uint256 gamma,
        uint256[N_COINS] memory xUnsorted,
        uint256 k0Prev
    ) internal pure returns (uint256) {

        uint256[N_COINS] memory x = xUnsorted;
        uint256 temp = x[0];
        if (x[0] < x[1]) {
            x[0] = x[1];
            x[1] = temp;
            temp = x[0];
        }
        if (x[0] < x[2]) {
            temp = x[0];
            x[0] = x[2];
            x[2] = temp;
        }
        if (x[1] < x[2]) {
            temp = x[1];
            x[1] = x[2];
            x[2] = temp;
        }

        if (x[0] == 0) revert CurveTricryptoMathLib__EmptyPool();

        uint256 s = x[0] + x[1] + x[2];
        uint256 d = 0;

        if (k0Prev == 0) {
            uint256 prod = ((x[0] * x[1]) / PRECISION) * x[2] / PRECISION;
            if (prod == 0) {
                d = 0;
            } else {
                d = N_COINS * cbrt(prod);
            }
        } else {
            if (s > 10**36) {
                d = cbrt(( ( (x[0] * x[1]) / 10**36) * x[2] / k0Prev) * 27 * 10**12);
            } else if (s > 10**24) {
                d = cbrt(( ( (x[0] * x[1]) / 10**24) * x[2] / k0Prev) * 27 * 10**6);
            } else {
                d = cbrt(( ( (x[0] * x[1]) / 10**18) * x[2] / k0Prev) * 27);
            }
        }

        uint256 k0 = 0;
        uint256 g1k0 = 0;
        uint256 mul1 = 0;
        uint256 mul2 = 0;
        uint256 negFprime = 0;
        uint256 dPlus = 0;
        uint256 dMinus = 0;
        uint256 dPrev = 0;
        uint256 diff = 0;
        uint256 frac = 0;

        for (uint256 iter = 0; iter < 255; iter++) {
            dPrev = d;

            k0 = (((((10**18 * x[0]) / d) * N_COINS) * x[1]) / d) * N_COINS;
            k0 = ((k0 * x[2]) / d) * N_COINS;

            g1k0 = gamma + 10**18;
            if (g1k0 > k0) {
                g1k0 = (g1k0 - k0) + 1;
            } else {
                g1k0 = (k0 - g1k0) + 1;
            }

            mul1 = (((((10**18 * d) / gamma) * g1k0) / gamma) * g1k0) * A_MULTIPLIER / ann;

            mul2 = (2 * 10**18 * N_COINS * k0) / g1k0;

            negFprime = (s + (s * mul2) / 10**18) + (mul1 * N_COINS) / k0 - (mul2 * d) / 10**18;

            dPlus = (d * (negFprime + s)) / negFprime;

            dMinus = (d * d) / negFprime;

            if (10**18 > k0) {
                dMinus = dMinus + ( (d * (mul1 / negFprime) / 10**18) * (10**18 - k0) ) / k0;
            } else {
                dMinus = dMinus - ( (d * (mul1 / negFprime) / 10**18) * (k0 - 10**18) ) / k0;
            }

            if (dPlus > dMinus) {
                d = dPlus - dMinus;
            } else {
                d = (dMinus - dPlus) / 2;
            }

            if (d > dPrev) diff = d - dPrev; else diff = dPrev - d;

            if (diff * 10**14 < (d < 10**16 ? 10**16 : d)) {
                for (uint256 idx = 0; idx < N_COINS; idx++) {
                    frac = (x[idx] * 10**18) / d;
                    if (frac < 10**16 || frac >= 10**20) revert CurveTricryptoMathLib__UnsafeFraction();
                }
                return d;
            }
        }

        revert CurveTricryptoMathLib__NewtonDidNotConverge();
    }
    
    /**
     * @notice Calculate new balance of token i after swap using cubic equation solver
     * @param ann Amplification coefficient multiplied by N^N (A * 27 for tricrypto)
     * @param gamma Concentration parameter controlling price curve shape
     * @param x Array of scaled token balances [x0, x1, x2]
     * @param d Current pool invariant D
     * @param i Index of the token to calculate new balance for
     * @return y The new balance of token i in scaled units
     * @return k0 Health metric of the pool state
     */
    function getY(
        uint256 ann,
        uint256 gamma,
        uint256[N_COINS] memory x,
        uint256 d,
        uint256 i
    ) internal pure returns (uint256 y, uint256 k0) {
        if (ann < MIN_A || ann > MAX_A) revert CurveTricryptoMathLib__UnsafeValueA();
        if (gamma < MIN_GAMMA || gamma > MAX_GAMMA) revert CurveTricryptoMathLib__UnsafeValueGamma();
        if (d < MIN_D || d > MAX_D) revert CurveTricryptoMathLib__UnsafeValueD();

        uint256 frac;
        for (uint256 loop = 0; loop < N_COINS; loop++) {
            if (loop != i) {
                frac = (x[loop] * PRECISION) / d;
                if (frac < MIN_BALANCE_FRACTION || frac > MAX_BALANCE_FRACTION) {
                    revert CurveTricryptoMathLib__UnsafeValueX();
                }
            }
        }
        
        uint256 j;
        uint256 k;
        if (i == 0) {
            j = 1;
            k = 2;
        } else if (i == 1) {
            j = 0;
            k = 2;
        } else {
            j = 0;
            k = 1;
        }
        
        int256 annInt = int256(ann);
        int256 gammaInt = int256(gamma);
        int256 dInt = int256(d);
        int256 xJ = int256(x[j]);
        int256 xK = int256(x[k]);
        int256 gamma2 = gammaInt * gammaInt;

        int256 a = int256(10**36) / int256(27);
        
        int256 b = (int256(10**36) / int256(9) + (2 * int256(10**18) * gammaInt) / int256(27)) 
                   - ((((dInt * dInt / xJ) * gamma2) * annInt / int256(27**2)) / int256(A_MULTIPLIER)) / xK;
        
        int256 c = (int256(10**36) / int256(9) + (gammaInt * (gammaInt + 4 * int256(10**18))) / int256(27))
                   + (((gamma2 * (xJ + xK - dInt) / dInt) * annInt) / int256(27)) / int256(A_MULTIPLIER);

        int256 dCoef = (int256(10**18) + gammaInt)**2 / int256(27);
        
        int256 d0 = abs(3 * a * c / b - b);

        int256 divider = 1;
        if (d0 > 10**48) {
            divider = 10**30;
        } else if (d0 > 10**44) {
            divider = 10**26;
        } else if (d0 > 10**40) {
            divider = 10**22;
        } else if (d0 > 10**36) {
            divider = 10**18;
        } else if (d0 > 10**32) {
            divider = 10**14;
        } else if (d0 > 10**28) {
            divider = 10**10;
        } else if (d0 > 10**24) {
            divider = 10**6;
        } else if (d0 > 10**20) {
            divider = 10**2;
        }

        int256 additionalPrec;
        if (abs(a) > abs(b)) {
            additionalPrec = abs(a / b);
            a = (a * additionalPrec) / divider;
            b = (b * additionalPrec) / divider;
            c = (c * additionalPrec) / divider;
            dCoef = (dCoef * additionalPrec) / divider;
        } else {
            additionalPrec = abs(b / a);
            a = (a / additionalPrec) / divider;
            b = (b / additionalPrec) / divider;
            c = (c / additionalPrec) / divider;
            dCoef = (dCoef / additionalPrec) / divider;
        }
        
        int256 ac3 = 3 * a * c;
        int256 delta0 = ac3 / b - b;
        int256 delta1 = (3 * ac3 / b) - (2 * b) - ((27 * a * a / b) * dCoef / b);
        
        int256 sqrtArg = delta1 * delta1 + (4 * delta0 * delta0 / b) * delta0;
        if (sqrtArg <= 0) {
            revert CurveTricryptoMathLib__NewtonDidNotConverge();
        }
        int256 sqrtVal = int256(isqrt(uint256(sqrtArg)));
        
        int256 bCbrt = b >= 0 ? int256(cbrt(uint256(b))) : -int256(cbrt(uint256(-b)));
        int256 secondCbrt = delta1 > 0 
            ? int256(cbrt(uint256(delta1 + sqrtVal) / 2))
            : -int256(cbrt(uint256(-(delta1 - sqrtVal)) / 2));
        int256 c1 = ((bCbrt * bCbrt / int256(10**18)) * secondCbrt) / int256(10**18);
        
        int256 rootK0 = (b + b * delta0 / c1 - c1) / 3;
        int256 root = ((((dInt * dInt / 27) / xK) * dInt) / xJ) * rootK0 / a;
        
        y = uint256(root);
        k0 = uint256((int256(10**18) * rootK0) / a);
        
        return (y, k0);
    }
}