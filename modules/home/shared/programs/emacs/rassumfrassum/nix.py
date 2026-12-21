import subprocess

from rassumfrassum.frassum import LspLogic, Server, DirectResponse
from rassumfrassum.json import JSON
from rassumfrassum.util import dmerge

initialize_method = "initialize"
initialization_options = "initializationOptions"
workspace_configuration_method = "workspace/configuration"


def get_nix_path(params: JSON) -> str:
    return params.get("rootPath").rstrip("/")


def get_nix_host() -> str:
    # Same rule as nixos-unified's activate (`hostname -s`), which picks the
    # darwinConfigurations entry on `just switch`.
    return subprocess.run(
        ["hostname", "-s"], capture_output=True, text=True, check=True
    ).stdout.strip()


class NixLogic(LspLogic):
    async def on_client_request(
        self, method: str, params: JSON, servers: list[Server]
    ) -> list[Server] | DirectResponse:
        if method == initialize_method:
            darwin = f'(builtins.getFlake "{get_nix_path(params)}").darwinConfigurations.{get_nix_host()}'
            self.nixd_settings = {
                "nixpkgs": {"expr": "import <nixpkgs> { }"},
                "formatting": {"command": ["nixfmt"]},
                "options": {
                    "nixos": {"expr": f"{darwin}.options"},
                    # home-manager runs as a nix-darwin module here, so
                    # homeConfigurations is empty.
                    "home-manager": {
                        "expr": f"{darwin}.options.home-manager.users.type.getSubOptions []",
                    },
                },
            }
            params[initialization_options] = dmerge(
                params.get(initialization_options, {}),
                self.nixd_settings,
            )
        return await super().on_client_request(method, params, servers)

    async def on_server_request(
        self, method: str, params: JSON, source: Server
    ) -> DirectResponse | None:
        # nixd also pulls its settings; eglot has none and answers null,
        # which nixd rejects with "parse error expected object".
        if method == workspace_configuration_method:
            return DirectResponse(
                payload=[
                    self.nixd_settings if item.get("section") == "nixd" else None
                    for item in params.get("items", [])
                ]
            )
        return await super().on_server_request(method, params, source)


def servers():
    return [["nixd"]]


def logic_class():
    return NixLogic
