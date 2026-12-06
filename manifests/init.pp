# @summary Configure Fleet MDM instance
#
# @param hostname sets the hostname for Fleet instance
# @param datadir sets where the data is persisted
# @param private_key sets the random session key used by Fleet
# @param aws_access_key_id sets the AWS key to use for Route53 challenge
# @param aws_secret_access_key sets the AWS secret key to use for the Route53 challenge
# @param email sets the contact address for the certificate
# @param metrics_password sets the basic auth password for /metrics endpoint
# @param ip sets the address of the Docker container
# @param image sets the Docker image to fetch for the container
# @param backup_target sets the target repo for backups
# @param backup_password sets the encryption key for backup snapshots
# @param backup_environment sets the env vars to use for backups
# @param backup_rclone sets the config for an rclone backend
# @param wstep_cert sets the Windows MDM enrollment cert
# @param wstep_key sets the Windows MDM enrollment key
class fleet (
  String $hostname,
  String $datadir,
  String $private_key,
  String $aws_access_key_id,
  String $aws_secret_access_key,
  String $email,
  String $metrics_password,
  String $ip = '172.17.0.2',
  String $image = 'fleetdm/fleet:main',
  Optional[String] $backup_target = undef,
  Optional[String] $backup_password = undef,
  Optional[Hash[String, String]] $backup_environment = undef,
  Optional[String] $backup_rclone = undef,
  Optional[String] $wstep_cert = undef,
  Optional[String] $wstep_key = undef,
) {
  include fleet::mysql
  include fleet::redis

  $hook_script =  "#!/usr/bin/env bash
cp \$LEGO_HOOK_CERT_PATH ${datadir}/certs/cert
cp \$LEGO_HOOK_CERT_KEY_PATH ${datadir}/certs/key
chown 100 ${datadir}/certs/cert ${datadir}/certs/key
/usr/bin/systemctl restart container@fleet"

  $args = [
    "--ip ${ip}",
    "-v ${datadir}/certs:/certs",
    "-e FLEET_REDIS_ADDRESS=${fleet::redis::ip}:6379",
    "-e FLEET_REDIS_PASSWORD=${fleet::redis::password}",
    "-e FLEET_MYSQL_ADDRESS=${fleet::mysql::ip}",
    '-e FLEET_MYSQL_DATABASE=fleet',
    '-e FLEET_MYSQL_USERNAME=fleet',
    "-e FLEET_MYSQL_PASSWORD=${fleet::mysql::service_password}",
    '-e FLEET_SERVER_ADDRESS=0.0.0.0:8080',
    '-e FLEET_SERVER_CERT=/certs/cert',
    '-e FLEET_SERVER_KEY=/certs/key',
    "-e FLEET_SERVER_PRIVATE_KEY=${private_key}",
    '-e FLEET_PROMETHEUS_BASIC_AUTH_USERNAME=prom',
    "-e FLEET_PROMETHEUS_BASIC_AUTH_PASSWORD=${metrics_password}",
  ]

  if $wstep_cert and $wstep_key {
    $wstep_cert_file = "${datadir}/certs/windows.crt"
    $wstep_key_file = "${datadir}/certs/windows.key"

    $windows_args = [
      "-e FLEET_MDM_WINDOWS_WSTEP_IDENTITY_CERT=${wstep_cert_file}",
      "-e FLEET_MDM_WINDOWS_WSTEP_IDENTITY_KEY=${wstep_key_file}",
    ]

    file { $wstep_cert_file:
      ensure   => file,
      contents => $wstep_cert,
      owner    => 'root',
      group    => 'root',
      mode     => '0644',
    }

    -> file { $wstep_key_file:
      ensure   => file,
      contents => $wstep_key,
      owner    => 'root',
      group    => 'root',
      mode     => '0644',
      before   => Docker::Container['fleet'],
    }
  } else {
    $windows_args = []

    file { [$wstep_cert_file, $wstep_key_file]:
      ensure => absent,
    }
  }

  $all_args = $args + $windows_args

  file { [
      $datadir,
      "${datadir}/certs",
    ]:
      ensure => directory,
  }

  -> acme::certificate { $hostname:
    hook_script           => $hook_script,
    aws_access_key_id     => $aws_access_key_id,
    aws_secret_access_key => $aws_secret_access_key,
    email                 => $email,
  }

  -> firewall { '100 dnat for fleet web':
    chain  => 'DOCKER_EXPOSE',
    jump   => 'DNAT',
    proto  => 'tcp',
    dport  => 443,
    todest => "${ip}:8080",
    table  => 'nat',
  }

  -> docker::container { 'fleet':
    image => $image,
    args  => $all_args,
    cmd   => 'sh -c \"/usr/bin/fleet prepare db --no-prompt && /usr/bin/fleet serve\"',
  }
}
