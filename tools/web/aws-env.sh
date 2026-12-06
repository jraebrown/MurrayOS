# Sourced by the scripts that talk to lordos.org's AWS account (tools/web/deploy.sh,
# tools/web/cdn-apt-behaviors.sh, tools/release/apt-repo.sh; tools/web/stats.mjs reads the same file).
# The account's names and ids are not kept in the repository: they live in a private file on the
# maintainer's machines, ~/.aws/.murrayos-deploy-env (MURRAYOS_DEPLOY_ENV overrides the path), with
# KEY=value lines:
#
#   MURRAYOS_AWS_PROFILE=<the AWS CLI profile that deploys the site>
#   MURRAYOS_S3_BUCKET=<the S3 bucket behind the site>
#   MURRAYOS_CF_DISTRIBUTION=<the CloudFront distribution id>
#   MURRAYOS_STATS_LOG_GROUP=<the CloudWatch Logs group of the visit statistics> (stats.mjs only)
#
# Only those keys are read; the file is parsed, never executed. Values already in the
# environment win over the file.
murrayos_aws_env() {
  _f=${MURRAYOS_DEPLOY_ENV:-$HOME/.aws/.murrayos-deploy-env}
  if [ -r "$_f" ]; then
    while IFS= read -r _line || [ -n "$_line" ]; do
      case $_line in
        MURRAYOS_AWS_PROFILE=*) [ -n "${MURRAYOS_AWS_PROFILE:-}" ] || MURRAYOS_AWS_PROFILE=${_line#*=} ;;
        MURRAYOS_S3_BUCKET=*) [ -n "${MURRAYOS_S3_BUCKET:-}" ] || MURRAYOS_S3_BUCKET=${_line#*=} ;;
        MURRAYOS_CF_DISTRIBUTION=*) [ -n "${MURRAYOS_CF_DISTRIBUTION:-}" ] || MURRAYOS_CF_DISTRIBUTION=${_line#*=} ;;
      esac
    done < "$_f"
  fi
  for _k in "$@"; do
    eval "_v=\${$_k:-}"
    [ -n "$_v" ] || { echo "$_k is not set: put it in $_f (see tools/web/aws-env.sh)" >&2; exit 1; }
  done
  unset _f _line _k _v
}
