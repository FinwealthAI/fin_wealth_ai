# CLAUDE.md

Hướng dẫn cho Claude Code khi làm việc trong dự án này.

## Tổng quan

`mobile_finwealth` là app **Flutter** (package `fin_wealth`) — client di động của nền tảng đầu tư chứng khoán **Finwealth**. App tiêu thụ API của backend Django đặt tại `../finwealth` (`/home/tinphan/workspace/finwealth`). Giao diện và nghiệp vụ mobile bám theo web Django finwealth; label hiển thị cho người dùng dùng **tiếng Việt**.

- Flutter SDK Dart: `>=3.2.3 <4.0.0`
- Giao diện **dark-first** (theo `lib/theme/`).

## Lệnh thường dùng

```bash
flutter pub get                                   # cài deps
flutter run                                        # chạy (mặc định gọi backend production)
flutter run --dart-define=USE_LOCAL_BACKEND=true   # chạy với backend local
flutter analyze                                    # lint/phân tích tĩnh
flutter test                                       # chạy test
dart run build_runner build --delete-conflicting-outputs  # sinh code json_serializable
```

## Kiến trúc

Phân tầng: **UI (screens/widgets) → BLoC → Repository → Dio → Backend Django**.

- **State management**: `flutter_bloc`. Các BLoC chính trong `lib/blocs/`: `auth/` (AuthBloc — login, refresh token, hết hạn tài khoản), `search/` (SearchBloc), `market/` (MarketBloc), `stock_reports/` (StockReportsBloc). Nhiều màn hình V2 dùng `StatefulWidget` gọi thẳng repository.
- **Repository**: `lib/respositories/` (lưu ý: thư mục viết là `respositories`, không phải `repositories`) — `auth_repository.dart`, `watchlist_repository.dart`, `market_evaluation_repository.dart`, `strategy_repository.dart`, `blog_repository.dart`, ...
- **Networking**: `dio`. Auth bằng **JWT** — header `Authorization: Bearer <token>`, có interceptor tự refresh khi gặp 401. Token lưu trong `flutter_secure_storage`; conversation id / cache nhẹ trong `shared_preferences`.
- **Routing**: named-route khai báo trong `lib/main.dart` (`/splash-v2`, `/login-v2`, `/v2`, `/stock-detail-v2`, ...). Hub điều hướng chính là `RootShellV2` (`lib/screens/v2/root_shell_v2.dart`), bám logic web (`preferred_ui`: `agent` mặc định / `advanced` = "Phân tích sâu"): **mặc định mở thẳng màn Chat** (`ChatScreenV2` nhúng trong shell, AppBar có hamburger mở menu trái). Bottom nav **4 tab** (Home / Strategy / Market Evaluation / More) chỉ hiện sau khi chọn **"Phân tích sâu"** trong menu; FAB "Mr.Wealth" ở giữa thanh tab đưa về lại Chat (back cũng về Chat). Hai giao diện nằm chung một `IndexedStack` (tab chỉ dựng lần đầu vào "Phân tích sâu") nên chuyển qua lại không mất hội thoại đang stream. Mỗi lần mở app luôn vào Chat (không nhớ giao diện). Khi hết lượt hỏi miễn phí, khung chat có nút "Phân tích sâu" (như web). **Blog** nằm trong tab **More** (cùng Lọc cổ phiếu / Tính margin / Biểu đồ kinh tế). Icon tab: Strategy `rocket_launch`, Market `speed` (để phân biệt rõ). Các màn con push bằng `MaterialPageRoute`; `ChatScreenV2` được push riêng (không có `menuDrawer`) khi mở từ chi tiết cổ phiếu.

## Cấu trúc `lib/`

```
lib/
├── blocs/            # BLoC state (auth, market, search, stock_reports)
├── config/           # api_config.dart (base URL/endpoints), secrets.dart (OAuth)
├── models/           # data models (dashboard_home, market_evaluation, watchlist_item,
│                     #   stock_*, chat_models, blog_post, ...)
├── respositories/    # tầng dữ liệu (gọi Dio) — CHÚ Ý chính tả
├── screens/v2/       # toàn bộ màn hình đang dùng (kiến trúc V2)
├── services/         # chat_history_service.dart, ...
├── widgets/          # common/, dashboard/, stock_detail/, strategy/, blog/ ...
├── theme/            # design system
├── utils/            # currency_formatter, date_formatter, strategy_icon
└── main.dart         # entry + named routes
```

Màn hình sống trong `lib/screens/v2/` (hậu tố `_v2`): `home_screen_v2`, `chat_screen_v2`, `ai_toolbox_screen_v2`, `ai_report_screen_v2`, `strategy_screen_v2`, `stock_detail_screen_v2`, `market_evaluation_screen_v2`, `screener_screen_v2`, `margin_screen_v2`, `portfolio_list_screen_v2`, `portfolio_alias_screen_v2`, `blog_screen_v2`, `reports_screen_v2`, `notifications_screen_v2`, `profile_screen_v2`, `upgrade_screen_v2`, `login/signup/forgot/change_password`, `splash_screen_v2`, `root_shell_v2`.

## Bí danh danh mục (`lib/services/portfolio_alias_service.dart`)

Danh mục (UserMarginProfile) hay mang tên khách. Tên thật chỉ lưu **trên máy** (`flutter_secure_storage`, khoá `portfolio_alias_*`); server Finwealth, Mr.Wealth và MCP chỉ nhận **bí danh** (trường `account_name`). Mở trên web hay máy khác chỉ thấy bí danh.
- Màn `portfolio_alias_screen_v2` (nút thẻ tên trên "Quản lý danh mục"): sửa tên thật / bí danh từng danh mục; đổi bí danh = đọc `margin/profiles/?id=` rồi POST lại với `account_name` mới.
- Trình giả lập Margin lưu bằng hộp thoại hai ô (`AliasDialog`): tên thật (chỉ trên máy) và bí danh (mặc định "Danh mục N", trùng thì thêm " (2)").
- comm-radar là **tuỳ chọn, mặc định tắt** (dự án cộng đồng, không phải ai cũng có): nhập địa chỉ `…/internal/aliases` + token đọc, rồi nối từng danh mục với một người bên comm-radar để dùng chung bí danh (gợi ý từ `POST …/match`, theo `moved` khi hai người bị gộp). Chỉ gọi API, không đọc DB của comm-radar. Bản web/PWA gọi từ trình duyệt nên comm-radar phải khai `ALIASES_CORS_ORIGINS=<địa chỉ trang>` trong `.env` của nó (thiếu thì trình duyệt chặn, app chỉ thấy lỗi mạng); `DioRadarClient.describeError` báo theo nguyên nhân (token / hết giờ chờ / chứng chỉ / CORS).
- Không ghi log tên thật. Test: `test/portfolio_alias_service_test.dart` (tên giả, kho nhớ giả, comm-radar giả).

## Cấu hình API

`lib/config/api_config.dart`:
- Production: `https://finwealth.vn`
- Local: `http://localhost:8000` (web/desktop) hoặc `http://10.0.2.2:8000` (Android emulator)
- Chọn bằng `--dart-define=USE_LOCAL_BACKEND=true` (mặc định bật ở debug).

Tiền tố endpoint:
- `{baseUrl}/mobile/api` — phần lớn API riêng cho mobile (dashboard-home, market-evaluation, screener, margin, blog, account-status, value-chain, charts...).
- `{baseUrl}/api` — auth, reports, workflows, **chat** (`/api/chat/...`).
- `{baseUrl}/watchlist`, `{baseUrl}/filter-stock/api/v1` — watchlist & marketplace chiến lược.

Auth: `POST /mobile/api/token/` (login), `/mobile/api/token/refresh/` (refresh).

## Design system (`lib/theme/`)

- `app_colors.dart` — bảng màu dark-first (brand purple `#7C3AED`, blue `#2563EB`; nền `darkBg #0D0F17`, surface `darkSurface`/`darkSurfaceElevated`; text primary/secondary/muted; `purpleGlow`).
- `app_typography.dart` — font **Inter**.
- `app_spacing.dart` — thang spacing (xs4 … xxxl48) và border-radius (sm8 … pill999).
- Tham khảo `lib/theme/DESIGN_GUIDE.md`. Ưu tiên tái dùng widget trong `lib/widgets/common/` (vd `FwAppBar`, `FwFilterPill`).

## Chat / Agent (Mr.Wealth)

Backend đã có **Agent V2 (Native ReAct Orchestrator)** trong app Django `agent` — pipeline nhiều bước: classify → chạy các agent (retrieve) → tổng hợp (synthesize), stream kết quả qua **SSE**.

Mobile đã code lại phần chat thành **V3** bám pipeline Agent V2 (class vẫn tên `ChatScreenV2` để giữ wiring). Các file:
- `lib/screens/v2/chat_screen_v2.dart` — UI chat V3: hiển thị panel tiến trình agent (classify card + các bước agent) **chỉ khi đang stream** rồi tự ẩn; bộ chọn **mức phân tích Nhanh/Chuyên sâu/Tối đa** (lấy từ `effort-levels/`, chỉ hiện cho tier pro, Tối đa khoá nếu chưa được cấp quyền — như web); tự nhận diện ticker từ `valid-tickers`; like/dislike + copy; drawer danh sách hội thoại (mở/đổi tên/xoá/mới); suggested prompts. Hiệu ứng "đang gõ" dùng widget `_TypingDots` (3 chấm, KHÔNG dùng `CircularProgressIndicator`). Auto-scroll bám đáy theo từng chunk qua `_followStream()` (chỉ cuộn khi user đang ở gần đáy); nút scroll-to-bottom đổi sang tím nổi bật khi đang stream. Bảng markdown render qua `_ScrollableTableBuilder` (`builders: {'table': ...}`) → **cuộn ngang**, cột giữ độ rộng tự nhiên (giống Claude/ChatGPT/Gemini app), tránh bị bóp vỡ chữ.
- `lib/services/chat_history_service.dart` — `streamMessage()` trả `Stream<Map>` đã decode từng event SSE (kèm sentinel `{type:'__done__'}`); thêm `getValidTickers()` (cache), `listConversations()`, `renameConversation()`, `deleteConversation()`.
- `lib/models/chat_models.dart` — `ChatMode` (flash/pro), `AgentStep` + `AgentStepStatus`, `ClassifyEvent`, `ChatConversationSummary`, `ChatMessage` (steps/classify/mode/ticker/rating/isStreaming), `ChatFeedback`.

- `lib/services/chat_sse*.dart` — **chỉ cho web** (`kIsWeb`): Dio trên web chạy bằng `XMLHttpRequest` nên KHÔNG stream được và có trần timeout tổng 45s (heartbeat không gia hạn) → `streamMessage()` dùng `fetch` + `ReadableStream` thay Dio. Native vẫn dùng Dio `ResponseType.stream`. Đừng đưa SSE về lại Dio trên web.

Dependency thêm: `markdown` (để custom `MarkdownElementBuilder` cho bảng).

Endpoint (đều dưới `{baseUrl}/api/chat/`): `send/` (POST, SSE stream), `stop/`, `feedback/`, `conversations/`, `conversations[/<id>]/messages/`, `conversations[/<id>]/rename/`, `conversations[/<id>]/delete/`, `valid-tickers/`, `effort-levels/` (GET → `{pro_mode_enabled, levels[{key,label,tag,description,restricted,allowed}]}`; mode gửi lên là `flash`/`pro`/`max`).

**Wire format SSE của `POST /api/chat/send/`** (mỗi sự kiện là `data: {json}\n\n`, kết thúc `data: [DONE]\n\n`):
1. `{conversation_id, task_id}`
2. `{message_id, task_id}`
3. `{type:"classify", intent, ticker, activated_agents[], reasoning, mode}`
4. mỗi agent: `{type:"agent_start", role_id, label, icon, version}` → `{type:"agent_done", role_id, elapsed_ms, summary}` (có thể có `agent_error`, `skill_loaded`)
5. token trả lời: `{answer:"<chunk>"}` (ghép thành markdown)
6. `[DONE]`

Request body: `{ query, conversation_id?, mode: "flash"|"pro", inputs: { category?, ticker? } }`.

Nguồn tham chiếu backend: `../finwealth/agent/views.py` (`send_chat_message`), `../finwealth/agent/agent_service.py` (`run_pipeline` / `stream_response`), `../finwealth/agent/urls.py`.

## PWA (bản web m.finwealth.vn)

Bản web là PWA cài được lên màn hình chính — chi tiết, lý do "đừng hoàn nguyên", cấu hình nginx, công tắc tắt khẩn cấp ở [docs/pwa.md](docs/pwa.md).

- `web/sw.js` là KHUÔN: CI chạy `python3 tool/pwa_build.py build/web` sau `flutter build web` để điền bản kê tệp + SHA-256 (hỏng → không deploy). Build web tay để deploy thì cũng phải chạy bước này.
- `web/flutter_bootstrap.js` cố ý KHÔNG đăng ký service worker của Flutter (đã khai tử).
- Phía Dart: `lib/pwa/` (`Pwa.*` trả "không hỗ trợ" trên Android/iOS native — import có điều kiện); tên hàm `window.fwPwa` trong `web/index.html` phải khớp `lib/pwa/pwa_web.dart`.
- Splash HTML trong `web/index.html` vẽ giống hệt `SplashScreenV2` — sửa một bên thì sửa bên kia.
- Icon web sinh bằng `python3 tool/make_pwa_icons.py` (cần Pillow); phải là PNG thật, vuông.
- Mọi tệp trong `web/` được phát hành công khai — không để ghi chú/tài liệu ở đó.

## Quy ước

- Bám theme + widget có sẵn; không hardcode màu/spacing.
- Label người dùng bằng tiếng Việt.
- Model JSON dùng `json_serializable` (chạy `build_runner` sau khi sửa model có annotation).
- Khi đổi tầng dữ liệu, sửa ở `respositories/` + `models/`, không nhét logic API vào widget.
