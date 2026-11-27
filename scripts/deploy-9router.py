#!/usr/bin/env python3
"""Build and deploy 9router on the Swarm node holding its SQLite volume."""

import json
import os
from pathlib import Path
import subprocess
import sys
import time


ROUTER_DIR = Path(__file__).resolve().parents[1] / "9router"
SERVICE = "ninerouter_9router"
VOLUME = "ninerouter_data"
SERVICE_FILTER = f"label=com.docker.swarm.service.name={SERVICE}"


def docker(*args, **kwargs):
    return subprocess.run(("docker", *args), cwd=ROUTER_DIR, check=True, **kwargs)


def docker_output(*args, **kwargs):
    return docker(*args, stdout=subprocess.PIPE, text=True, **kwargs).stdout.strip()


def main():
    node_id = docker_output("info", "--format", "{{.Swarm.NodeID}}")
    if not node_id:
        sys.exit("Este host precisa participar do Swarm.")
    docker("volume", "inspect", VOLUME, stdout=subprocess.DEVNULL)

    containers = docker_output("ps", "-q", "--filter", f"volume={VOLUME}").splitlines()
    for container in containers:
        owner = docker_output(
            "inspect", "--format", '{{index .Config.Labels "com.docker.swarm.service.name"}}',
            container,
        )
        if owner != SERVICE:
            sys.exit(f"Há um contêiner fora de {SERVICE} usando {VOLUME}.")

    env = dict(os.environ, NINEROUTER_NODE_ID=node_id)
    config = json.loads(docker_output(
        "compose", "--env-file", ".env", "config", "--format", "json", env=env,
    ))
    router = config["services"]["9router"]
    env.update(router["environment"])

    docker("stack", "config", "-c", "docker-compose.yml", env=env, stdout=subprocess.DEVNULL)
    docker("build", "--target", "runtime", "-t", router["image"], ".")

    # The Compose file stages zero replicas so the first writer starts with its PID limit.
    docker(
        "stack", "deploy", "--detach=true", "--resolve-image", "never",
        "-c", "docker-compose.yml", "ninerouter", env=env,
    )
    for _ in range(60):
        if not docker_output("ps", "-q", "--filter", SERVICE_FILTER):
            break
        time.sleep(1)
    else:
        sys.exit("A tarefa anterior ainda está ativa. A nova réplica não foi iniciada.")

    docker("service", "update", "--detach=true", "--limit-pids", "256", "--replicas", "1", SERVICE)
    for _ in range(150):
        containers = docker_output("ps", "-q", "--filter", SERVICE_FILTER).splitlines()
        if len(containers) == 1:
            health = docker_output(
                "inspect", "-f", "{{if .State.Health}}{{.State.Health.Status}}{{end}}", containers[0],
            )
            if health == "healthy":
                print(f"{SERVICE}: 1 réplica saudável no Swarm.")
                return
        time.sleep(2)
    sys.exit(f"O serviço não ficou saudável. Consulte docker service ps --no-trunc {SERVICE}.")


if __name__ == "__main__":
    main()
