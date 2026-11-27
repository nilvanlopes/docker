import importlib.util
from pathlib import Path
import unittest
from unittest.mock import call, patch


spec = importlib.util.spec_from_file_location(
    "deploy_9router", Path(__file__).with_name("deploy-9router.py")
)
deploy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(deploy)


class Deploy9routerTest(unittest.TestCase):
    @patch.object(deploy, "docker")
    @patch.object(deploy, "docker_output", side_effect=["manager-id", "foreign-container", ""])
    def test_refuses_a_second_writer(self, output, docker):
        with self.assertRaisesRegex(SystemExit, "usando ninerouter_data"):
            deploy.main()

        docker.assert_called_once_with("volume", "inspect", "ninerouter_data", stdout=deploy.subprocess.DEVNULL)
        self.assertEqual(output.call_args.args[-1], "foreign-container")

    @patch.object(deploy, "docker")
    @patch.object(deploy, "docker_output")
    def test_deploys_compose_image_before_starting_replica_with_pid_limit(self, output, docker):
        output.side_effect = [
            "manager-id", "",
            '{"services":{"9router":{"image":"local/9router:configured","environment":{}}}}',
            "", "new-container", "healthy",
        ]

        deploy.main()

        docker.assert_has_calls([
            call("build", "--target", "runtime", "-t", "local/9router:configured", "."),
            call("stack", "deploy", "--detach=true", "--resolve-image", "never",
                 "-c", "docker-compose.yml", "ninerouter", env=docker.call_args_list[3].kwargs["env"]),
            call("service", "update", "--detach=true", "--limit-pids", "256", "--replicas", "1", "ninerouter_9router"),
        ])
        self.assertEqual(docker.call_args_list[3].kwargs["env"]["NINEROUTER_NODE_ID"], "manager-id")


if __name__ == "__main__":
    unittest.main()
