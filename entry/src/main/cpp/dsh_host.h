/*
 * Swai <-> DeepSeek Harness (DSH) Host Process Manager
 *
 * Controls embedded/daemonized Node.js DSH server, handles stdout/stderr
 * redirection for automatic token and port discovery, and manages lifecycles.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef SW_DSH_HOST_H
#define SW_DSH_HOST_H

#include "dsh_state.h"

#include <atomic>
#include <map>
#include <memory>
#include <string>
#include <thread>
#include <vector>

namespace swshell {

struct DshHostOptions {
    std::string runtime_root;
    std::string workspace_root;
    std::string custom_node_path;
    std::map<std::string, std::string> env;
    std::vector<std::string> extra_args;
};

struct ParsedToolHttpBody {
    std::string request_id;
    std::string tool;
    std::string args_json;
    int64_t deadline_ms = 0;
};

bool ParseToolHttpBodyJson(const std::string& body, ParsedToolHttpBody& out);
bool ParseHostReadyBodyJson(const std::string& body, int& port, std::string& base_url, std::string& token);
int ComputePollTimeoutMs(int64_t deadline_ms, int64_t now_epoch_ms);

class DshHost {
public:
    static DshHost& GetInstance() {
        static DshHost instance;
        return instance;
    }

    bool Start(const DshHostOptions& options, std::string& errOut);
    void Stop();
    bool IsRunning() const;
    DshHostSnapshot GetSnapshot();

private:
    DshHost() = default;
    ~DshHost() { Stop(); }

    void StatusWatcherThread();
    void StartToolBridgeServer();
    void StopToolBridgeServer();
    void HandleToolHttpRequest(int client_fd);

    std::atomic<bool> is_running_{false};
    std::atomic<bool> stop_requested_{false};
    std::thread runner_thread_;
    std::thread status_watcher_thread_;
    std::thread tool_server_thread_;
    std::atomic<bool> tool_server_running_{false};
    int tool_server_fd_{-1};
    DshHostOptions current_options_;
};

} // namespace swshell

#endif // SW_DSH_HOST_H
