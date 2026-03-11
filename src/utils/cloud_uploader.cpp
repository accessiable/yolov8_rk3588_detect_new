#include "cloud_uploader.h"
#include <cstdlib>
#include <iostream>
#include <string>
#include <ctime>
#include <cstdio>
#include <cstring>
<<<<<<< HEAD
=======
#include <chrono>
#include <mutex>
>>>>>>> 6891abd (first commit)
#include <curl/curl.h>
#include <mysql/mysql.h>

static std::string g_endpoint;
static std::string g_apiKey;

// mysql configuration
static bool g_use_mysql = false;
static MYSQL *g_conn = nullptr;
static std::string g_db_table = "classroom_people_record";
static std::string g_classroom_id = "room-101";
<<<<<<< HEAD

bool initCloudUploader()
{
    // Hardcoded DB configuration (edit these values here)
    const char *db_host = "rm-cn-htd4o73a000028to.rwlb.rds.aliyuncs.com"; // <-- set your RDS endpoint
    const char *db_port = "3306";
    const char *db_user = "dbuser";                       // <-- set DB user
    const char *db_pass = "Aa3247166458";                       // <-- set DB password
    const char *db_name = "code2026";                       // <-- set DB name
    const char *db_table = "classroom_people_record";           // table name
    const char *classroom = "room101";                        // classroom id to write

    g_db_table = db_table;
    g_classroom_id = classroom;

    // force use mysql with hardcoded credentials
=======
static bool g_uploader_enabled = false;
static bool g_warned_disabled = false;
static bool g_uploader_log = false;
static long long g_upload_interval_ms = 1000;
static std::chrono::steady_clock::time_point g_last_upload_tp = std::chrono::steady_clock::time_point::min();
static std::mutex g_upload_mutex;

static void logMissingDbEnv(const char *db_host,
                            const char *db_user,
                            const char *db_pass,
                            const char *db_name)
{
    if (!g_uploader_log)
        return;

    std::cerr << "[CloudUploader] missing DB env:";
    if (!(db_host && db_host[0])) std::cerr << " CLOUD_DB_HOST";
    if (!(db_user && db_user[0])) std::cerr << " CLOUD_DB_USER";
    if (!(db_pass && db_pass[0])) std::cerr << " CLOUD_DB_PASS";
    if (!(db_name && db_name[0])) std::cerr << " CLOUD_DB_NAME";
    std::cerr << "\n";
}

bool initCloudUploader()
{
    const char *uploader_log = std::getenv("CLOUD_UPLOADER_LOG");
    g_uploader_log = (uploader_log && uploader_log[0] == '1');

    const char *upload_interval_ms = std::getenv("CLOUD_UPLOAD_INTERVAL_MS");
    if (upload_interval_ms && upload_interval_ms[0])
    {
        long long value = atoll(upload_interval_ms);
        if (value > 0)
        {
            g_upload_interval_ms = value;
        }
    }

    // First, allow configuring an HTTP endpoint via environment variables.
    const char *env_endpoint = std::getenv("CLOUD_ENDPOINT");
    const char *env_api_key = std::getenv("CLOUD_API_KEY");
    if (env_endpoint && env_endpoint[0])
    {
        g_endpoint = env_endpoint;
    }
    if (env_api_key && env_api_key[0])
    {
        g_apiKey = env_api_key;
    }

    // Otherwise, try MySQL if DB env vars are provided. Read env vars (optional).
    const char *db_host = std::getenv("CLOUD_DB_HOST");
    const char *db_port = std::getenv("CLOUD_DB_PORT");
    const char *db_user = std::getenv("CLOUD_DB_USER");
    const char *db_pass = std::getenv("CLOUD_DB_PASS");
    const char *db_name = std::getenv("CLOUD_DB_NAME");
    const char *db_table = std::getenv("CLOUD_DB_TABLE");
    const char *classroom = std::getenv("CLOUD_CLASSROOM_ID");

    if (db_table && db_table[0]) g_db_table = db_table;
    if (classroom && classroom[0]) g_classroom_id = classroom;

    bool db_ready = (db_host && db_host[0] && db_user && db_user[0] && db_pass && db_pass[0] && db_name && db_name[0]);

    // DB priority: when DB config is complete, write to DB first.
    if (!db_ready)
    {
        // If HTTP endpoint is provided, use endpoint path.
        if (!g_endpoint.empty())
        {
            g_uploader_enabled = true;
            g_use_mysql = false;
            curl_global_init(CURL_GLOBAL_DEFAULT);
            std::cout << "[CloudUploader] using HTTP endpoint: " << g_endpoint << "\n";
            return true;
        }

        // No DB and no endpoint: module remains inactive but initialized for safety.
        g_uploader_enabled = false;
        curl_global_init(CURL_GLOBAL_DEFAULT);
        if (g_uploader_log)
        {
            std::cerr << "[CloudUploader] no CLOUD_ENDPOINT and incomplete DB env vars; uploader disabled\n";
        }
        logMissingDbEnv(db_host, db_user, db_pass, db_name);
        return false;
    }

>>>>>>> 6891abd (first commit)
    g_use_mysql = true;
    unsigned int port = db_port ? atoi(db_port) : 3306;
    g_conn = mysql_init(nullptr);
    if (!g_conn)
    {
        std::cerr << "[CloudUploader] mysql_init failed" << std::endl;
        return false;
    }
    if (!mysql_real_connect(g_conn, db_host, db_user, db_pass, db_name, port, nullptr, 0))
    {
        std::cerr << "[CloudUploader] mysql connection error: " << mysql_error(g_conn) << std::endl;
        g_use_mysql = false;
<<<<<<< HEAD
        mysql_close(g_conn);
        g_conn = nullptr;
    }
    else
    {
        std::cout << "[CloudUploader] connected to MySQL " << db_host << " db=" << db_name << " table=" << g_db_table << "\n";
        // ensure table exists following the provided schema
=======
        g_uploader_enabled = false;
        mysql_close(g_conn);
        g_conn = nullptr;
        curl_global_init(CURL_GLOBAL_DEFAULT);
        return false;
    }
    else
    {
        g_uploader_enabled = true;
        std::cout << "[CloudUploader] connected to MySQL " << db_host << " db=" << db_name << " table=" << g_db_table << "\n";
>>>>>>> 6891abd (first commit)
        std::string create_sql = "CREATE TABLE IF NOT EXISTS `" + g_db_table + "` ("
                                 "`record_id` BIGINT NOT NULL AUTO_INCREMENT COMMENT '记录流水号',"
                                 "`classroom_id` VARCHAR(32) NOT NULL COMMENT '教室空间标识',"
                                 "`people_count` INT NOT NULL COMMENT '实时统计人数',"
                                 "`capture_time` DATETIME NOT NULL COMMENT '采集时间',"
                                 "`alert_status` TINYINT(1) NOT NULL COMMENT '是否有人 0=无人 1=有人',"
                                 "PRIMARY KEY (`record_id`),"
                                 "KEY `idx_classroom_time` (`classroom_id`,`capture_time`)"
                                 ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='教室人数监测记录表'";
        if (mysql_query(g_conn, create_sql.c_str()))
        {
            std::cerr << "[CloudUploader] failed to create table " << g_db_table << ": " << mysql_error(g_conn) << "\n";
        }
    }

<<<<<<< HEAD
    // still initialize curl globally in case later code uses endpoint path
=======
>>>>>>> 6891abd (first commit)
    curl_global_init(CURL_GLOBAL_DEFAULT);
    return true;
}

bool uploadPersonCount(int count)
{
<<<<<<< HEAD
    if (g_use_mysql && g_conn)
    {
=======
    std::lock_guard<std::mutex> lock(g_upload_mutex);

    if (!g_uploader_enabled)
    {
        if (g_uploader_log && !g_warned_disabled)
        {
            std::cerr << "[CloudUploader] uploader disabled; skipping uploads\n";
            g_warned_disabled = true;
        }
        return true;
    }

    auto now = std::chrono::steady_clock::now();
    if (g_last_upload_tp != std::chrono::steady_clock::time_point::min())
    {
        long long elapsed_ms = std::chrono::duration_cast<std::chrono::milliseconds>(now - g_last_upload_tp).count();
        if (elapsed_ms < g_upload_interval_ms)
        {
            return true;
        }
    }
    g_last_upload_tp = now;

    if (g_use_mysql && g_conn)
    {
        if (count < 0)
        {
            count = 0;
        }
>>>>>>> 6891abd (first commit)
        int alert = (count > 0) ? 1 : 0;

        // escape classroom id into buffer
        char esc_buf[256];
        unsigned long esc_len = mysql_real_escape_string(g_conn, esc_buf, g_classroom_id.c_str(), g_classroom_id.length());
        if (esc_len >= sizeof(esc_buf))
        {
            esc_len = sizeof(esc_buf) - 1;
            esc_buf[esc_len] = '\0';
        }
        else
        {
            esc_buf[esc_len] = '\0';
        }

        char query[512];
        // use server NOW() for capture_time to avoid timezone/clock issues
        snprintf(query, sizeof(query),
                 "INSERT INTO `%s` (`classroom_id`,`people_count`,`capture_time`,`alert_status`) VALUES ('%s', %d, NOW(), %d)",
                 g_db_table.c_str(), esc_buf, count, alert);
        if (mysql_query(g_conn, query))
        {
            std::cerr << "[CloudUploader] mysql insert error: " << mysql_error(g_conn) << "\n";
            return false;
        }
<<<<<<< HEAD
=======
        if (g_uploader_log)
        {
            std::cerr << "[CloudUploader] mysql insert ok classroom_id=" << g_classroom_id
                      << " people_count=" << count
                      << " capture_time=NOW()"
                      << " alert_status=" << alert << "\n";
        }
>>>>>>> 6891abd (first commit)
        return true;
    }

    // fallback: send via HTTP endpoint if configured
    if (g_endpoint.empty())
    {
<<<<<<< HEAD
        std::cerr << "[CloudUploader] endpoint not configured and DB not available\n";
        return false;
=======
        return true;
>>>>>>> 6891abd (first commit)
    }

    CURL *curl = curl_easy_init();
    if (!curl)
    {
        std::cerr << "[CloudUploader] failed to create CURL handle\n";
        return false;
    }

    std::string json = "{\"person_count\":" + std::to_string(count) + "}";
    struct curl_slist *headers = nullptr;
    headers = curl_slist_append(headers, "Content-Type: application/json");
    std::string keyHeader = "API-Key: " + g_apiKey;
    headers = curl_slist_append(headers, keyHeader.c_str());

    curl_easy_setopt(curl, CURLOPT_URL, g_endpoint.c_str());
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, json.c_str());
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, 5L);

    CURLcode res = curl_easy_perform(curl);
    bool ok = (res == CURLE_OK);
    if (!ok)
    {
        std::cerr << "[CloudUploader] curl error: " << curl_easy_strerror(res) << "\n";
    }

    curl_slist_free_all(headers);
    curl_easy_cleanup(curl);
    return ok;
}
