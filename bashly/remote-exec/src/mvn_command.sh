re::init

mvn_cmd="mvn"
[[ -x ./mvnw ]] && mvn_cmd="./mvnw"

# shellcheck disable=SC2154 # other_args is bashly's own catch_all array
goals=("${other_args[@]}")
[[ "${#goals[@]}" -eq 0 ]] && goals=("dependency:resolve-sources" "dependency:go-offline")

re::sync_project
re::run_remote "${mvn_cmd}" "${goals[@]}"
