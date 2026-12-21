from rassumfrassum.frassum import LspLogic, Server, DirectResponse
from rassumfrassum.json import JSON
from rassumfrassum.util import dmerge

initialize_method = "initialize"
initialization_options = "initializationOptions"
workspace_configuration_method = "workspace/configuration"

rust_analyzer_settings = {
    "check": {"command": "clippy"},
    "procMacro": {"enable": True},
    "diagnostics": {
        "disabled": ["unresolved-import"],
    },
    "inlayHint": {
        "parameterHints": {"enable": False},
        "typeHints": {"enable": False},
        "chainingHints": {"enable": False},
    },
}


class RustLogic(LspLogic):
    async def on_client_request(
        self, method: str, params: JSON, servers: list[Server]
    ) -> list[Server] | DirectResponse:
        if method == initialize_method:
            params[initialization_options] = dmerge(
                params.get(initialization_options, {}),
                rust_analyzer_settings,
            )
        return await super().on_client_request(method, params, servers)

    async def on_server_request(
        self, method: str, params: JSON, source: Server
    ) -> DirectResponse | None:
        # rust-analyzer also pulls its settings; answer with the same ones
        # instead of eglot's null.
        if method == workspace_configuration_method:
            return DirectResponse(
                payload=[
                    rust_analyzer_settings
                    if item.get("section") == "rust-analyzer"
                    else None
                    for item in params.get("items", [])
                ]
            )
        return await super().on_server_request(method, params, source)


def servers():
    return [["rust-analyzer"]]


def logic_class():
    return RustLogic
