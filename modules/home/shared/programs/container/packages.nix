{ pkgs, ... }:
let
  # Since 5.8.0 the kustomization namespace is no longer set on helmCharts
  # resources (kubernetes-sigs/kustomize#6058).
  kustomize = pkgs.kustomize.overrideAttrs (
    finalAttrs: prev: {
      version = "5.6.0";
      src = pkgs.fetchFromGitHub {
        owner = "kubernetes-sigs";
        repo = "kustomize";
        tag = "kustomize/v${finalAttrs.version}";
        hash = "sha256-KsdOosKDT+wWWLzeph5NfCOx96D7GncM0qDSBJxAzJ8=";
      };
      vendorHash = "sha256-ZYDrYhEWUEJFxFWj/LLrW8epLX2hJNqQ1CteShEbQ+M=";
    }
  );
  # kustomize 5.6 runs `helm version -c`, which helm 4 dropped. Helm 4 support
  # only arrived in 5.8.1, after the namespace regression, so helm stays on 3.
  kubernetes-helm = pkgs.kubernetes-helm.overrideAttrs (
    finalAttrs: prev: {
      version = "3.17.3";
      src = pkgs.fetchFromGitHub {
        owner = "helm";
        repo = "helm";
        rev = "v${finalAttrs.version}";
        hash = "sha256-1mOOG3MNFROnuZVUvLuspqNUUUctm6QDpCXP/6Di9H0=";
      };
      vendorHash = "sha256-IX4zZnu8+cb2mJxQHOmZLUVxyqfWvbsRQR3q02Wpx6c=";
      ldflags = [
        "-w"
        "-s"
        "-X helm.sh/helm/v3/internal/version.version=v${finalAttrs.version}"
        "-X helm.sh/helm/v3/internal/version.gitCommit=${finalAttrs.src.rev}"
        "-X helm.sh/helm/v3/internal/version.gitTreeState=clean"
      ];
      preBuild = "";
      preCheck = "";
      doCheck = false;
    }
  );
in
{
  home.packages = with pkgs; [
    # docker
    docker
    docker-buildx
    docker-compose

    docker-language-server

    #docker-credential-helpers
    dive
    istioctl

    regctl

    # k8s
    kubectl
    krew
    k9s
    kustomize
    kubernetes-helm
    kubectl-explore
    kubebuilder
    argocd

    stern

    cloudflared
  ];
  programs.zsh.envExtra = ''
    export KUBECONFIG="$HOME/.kube/config"
    # krew
    export PATH="''${KREW_ROOT:-$HOME/.krew}/bin:$PATH"
  '';
}
