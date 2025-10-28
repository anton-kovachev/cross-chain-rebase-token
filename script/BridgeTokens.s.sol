// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {IRouterClient} from "@ccip/contracts/src/v0.8/ccip/interfaces/IRouterClient.sol";
import {Client} from "@ccip/contracts/src/v0.8/ccip/libraries/Client.sol";
import {IERC20} from "@ccip/contracts/src/v0.8/vendor/openzeppelin-solidity/v4.8.3/contracts/token/ERC20/IERC20.sol";

contract BridgeTokens is Script {
    function run(
        address _routerAddress,
        uint64 _destinationChainSelector,
        address _receiverAddress,
        address _tokenToSendAddress,
        uint256 _tokenAmountToSend,
        address _localLinkTokenAddress
    ) public {
        Client.EVMTokenAmount[]
            memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({
            token: _tokenToSendAddress,
            amount: _tokenAmountToSend
        });
        Client.EVM2AnyMessage memory message = Client.EVM2AnyMessage({
            receiver: abi.encode(_receiverAddress),
            data: "",
            tokenAmounts: tokenAmounts,
            feeToken: _localLinkTokenAddress,
            extraArgs: Client._argsToBytes(Client.EVMExtraArgsV1({gasLimit: 0}))
        });

        vm.startBroadcast();
        uint256 ccipFees = IRouterClient(_routerAddress).getFee(
            _destinationChainSelector,
            message
        );

        IERC20(_localLinkTokenAddress).approve(_routerAddress, ccipFees);
        IERC20(_tokenToSendAddress).approve(_routerAddress, _tokenAmountToSend);
        IRouterClient(_routerAddress).ccipSend(
            _destinationChainSelector,
            message
        );
        vm.stopBroadcast();
    }
}
