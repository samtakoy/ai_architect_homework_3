workspace "AI-система персонализированных рекомендаций" "Архитектура для кейса крупного ритейлера" {

    !decisions adr
    !docs docs

    # !identifiers hierarchical

    model {

        # --- Акторы ---
        customer = person "Покупатель" "Авторизованный покупатель интернет-магазина"

        anonymousCustomer = person "Анонимный Покупатель" "Неавторизованный покупатель интернет-магазина"

        offlineCustomer = person "Оффлайн-Покупатель" "Покупатель офлайн-магазина (1С:Розница)"

        dataEngineer = person "Data Engineer" "Управление обучением моделей и контроль их качества"

        # --- Внешние системы ---
        gaService = softwareSystem "Google Analytics 4" "Веб-аналитика поведения пользователей" {
            tags "External"
        }

        s1sService = softwareSystem "1С" "1С:Розница — каталог, чеки, заказы (офлайн + онлайн)" {
            tags "External"
        }

        llmProvider = softwareSystem "LLM Provider" "Провайдер LLP API" {
            tags "External"
        }

        # --- Текущая система ---
        onlineShop = softwareSystem "Интернет-магазин" "Интернет-магазин TechnoMart (сайт + мобильное приложение)" {
            tags "Current System"

            backendService = container "Backend Service" "Бизнес-логика, страницы и административный интерфейс магазина" "PHP (Bitrix)"

            group "Клиентские приложения" {
                webApp = container "Web App" "Интерфейс интернет-магазина и сбор событий поведения пользователей" "Browser, JavaScript"

                mobileApp = container "Mobile App" "Мобильное приложение (вне скоупа MVP)" "KMP"
            }

            database = container "Database" "Хранение данных о товарах, пользователях и заказах" "MySQL" {
                tags "Database"
            }
        }

        # --- Целевая система (MVP) ---
        recommender = softwareSystem "Рекомендательная система" "Система персонализированных рекомендаций" {
            tags "Target System"

            # --- Горячий путь (≤ 200 мс) ---
            group "Онлайн-путь (≤ 200 мс)" {
                recApi = container "Recommendation API" "Интеграция магазина с рекомендательной системой" "FastAPI (PoC)" {
                    apiController = component "API Controller" "Прием и валидация запросов на рекомендации" "FastAPI"
                    contextBuilder = component "Context Builder" "Формирование контекста запроса на рекомендации" "Python"
                    cacheManager = component "Cache Manager" "Доступ к кэшированным рекомендациям и популярным товарам" "Python (Redis)"
                    mlClient = component "ML Client" "Взаимодействие Recommendation API с ML Serving" "Python (HTTP)"
                    responseAssembler = component "Response Assembler" "Формирование ответа с блоком рекомендаций" "Python"

                    apiController -> contextBuilder "Build context" "Function call"
                    apiController -> cacheManager "Read/write rec:i2i:*; read popular:*" "Function call"
                    apiController -> mlClient "Request ML inference" "Function call"
                    apiController -> responseAssembler "Assemble block" "Function call"
                }
                recCache = container "Recommendation Cache" "Кэширование рекомендаций, популярных товаров, текстов и остатков SKU" "Redis" {
                    tags "Database"
                }
                sessionStore = container "Session Store" "События сессий анонимов в реальном времени (view/favorite/compare)" "Redis" {
                    tags "Database"
                }
                mlServing = container "ML Serving" "Вычисление рекомендаций по обученной модели" "Python Service" {
                    inferenceController = component "Inference Controller" "Оркестрирует построение вектора, поиск и фильтрацию рекомендаций" "Python"
                    queryVectorBuilder = component "Query Vector Builder" "Читает вектор пользователя и объединяет его с сессионным вектором" "Python"
                    sessionVectorBuilder = component "Session Vector Builder" "Строит сессионный вектор из событий и векторов просмотренных товаров" "Python"
                    annRetriever = component "ANN Retriever" "Использует FAISS-индекс для поиска 100–500 кандидатов" "Python (FAISS)"
                    candidateFilter = component "Candidate Filter" "Оставляет подходящие товары: проверяет остатки и убирает дубли" "Python"
                    fallbackProvider = component "Fallback Provider" "Возвращает популярное или похожие товары, если персонализация невозможна" "Python"
                    modelBundleLoader = component "Model Bundle Loader" "Загружает модель в память" "Python"
                    activeModelBundle = component "Данные активной модели" "Векторы пользователей/товаров и FAISS-индекс" "In-memory" {
                        tags "Database" "InMemory"
                    }

                    inferenceController -> queryVectorBuilder "Построить вектор запроса" "Function call"
                    queryVectorBuilder -> sessionVectorBuilder "Построить вектор сессии по векторам товаров" "Function call"
                    queryVectorBuilder -> activeModelBundle "Читает вектор пользователя" "In-memory read"
                    sessionVectorBuilder -> activeModelBundle "Читает векторы товаров" "In-memory read"
                    annRetriever -> activeModelBundle "Ищет кандидатов через FAISS" "In-memory read/search"
                    modelBundleLoader -> activeModelBundle "Атомарно заменяет данные модели" "In-memory reference swap"
                    inferenceController -> annRetriever "Найти 100–500 кандидатов" "Function call"
                    inferenceController -> candidateFilter "Отфильтровать кандидатов" "Function call"
                    inferenceController -> fallbackProvider "Запросить резервные рекомендации" "Function call"
                    fallbackProvider -> annRetriever "Найти похожие товары (item-to-item)" "Function call"
                }
            }

            # --- Асинхронный контур LLM ---
            group "LLM-контур (асинхронный)" {
                llmGateway = container "LLM Gateway" "PII-scrub (ФИО/телефоны/адреса), валидация и логирование LLM-вызовов" "Python/Go (PoC)"
                textGenerator = container "Text Generator" "Генерация текстов для рекомендаций" "Python (PoC)"
            }

            # --- Офлайн-контур (обучение и данные) ---
            group "Офлайн-контур" {
                scheduler = container "Scheduler" "Триггер обучения по расписанию/событию (Airflow)" "Airflow"
                pipeline = container "Training Pipeline" "Обучение и переобучение, публикация версий модели" "Python"
                modelRegistry = container "Model Registry" "Хранение версий модели и указателя Production" "MLflow + S3 artifact storage (PoC)" {
                    tags "Database"
                }
                featureStore = container "Feature Store" "Хранение признаков пользователей и товаров для обучения моделей. Эмбеддинги не хранятся" "Redis/Postgres + S3/Parquet (PoC)" {
                    tags "Database"
                }
            }

            # --- Инжест данных (вне горячего пути) ---
            group "Инжест данных" {
                eventCollector = container "Event Collector" "Приём событий: показы, клики, просмотры, избранное, сравнение, корзина." "Kafka"
                rawStorage = container "Raw Storage" "Сырые события (Parquet)" "S3, Parquet" {
                    tags "Database"
                }
            }
        }

        # --- Связи (текущие) ---
        # Клиентские каналы: единый шаблон связей (запрос/ответ + телеметрия), различия только в технологии
        customer -> webApp "Использует" "Браузер"
        anonymousCustomer -> webApp "Использует (без логина)" "Браузер"
        customer -> mobileApp "Использует" "iOS/Android"
        anonymousCustomer -> mobileApp "Использует (без логина)" "iOS/Android"
        webApp -> backendService "Пользовательский интерфейс интернет-магазина" "HTTPS"
        mobileApp -> backendService "Запросы и действия пользователя" "REST, JSON/HTTPS"

        backendService -> database "Читает/пишет" "SQL"

        backendService -> s1sService "Синхронизирует заказы, чеки и каталог" "HTTPS/XML"

        backendService -> gaService "Отправляет события" "HTTPS/JSON"

        offlineCustomer -> s1sService "Покупает в офлайн-магазине" "Касса, 1С:Розница"

        # --- Связи (рекомендации): компоненты напрямую ---
        cacheManager -> recCache "Read/write rec:i2i:*; read popular:*" "Redis (RESP)"
        mlClient -> inferenceController "Запрашивает вычисление рекомендаций" "REST, JSON/HTTPS"

        # --- Связи (рекомендации) ---
        # Единственная точка врезки в сайт: ядро Bitrix не трогаем.
        # A/B split — на сайте (фича-флаг), сервис только отдаёт блок.
        requestRec = backendService -> apiController "Запрашивает блок рекомендаций" "REST, JSON/HTTPS"
        responseRec = apiController -> backendService "Возвращает блок рекомендаций" "REST, JSON/HTTPS"
        backendService -> recCache "Записывает остатки и активность SKU" "Redis (RESP)"

        backendService -> eventCollector "События: показы, клики, корзина, избранное, сравнение (серверные)" "HTTP, fire-and-forget"
        webApp -> eventCollector "Отправляет события пользователя" "HTTPS, fire-and-forget"
        mobileApp -> eventCollector "Отправляет события пользователя" "HTTPS, fire-and-forget"

        eventCollector -> rawStorage "Пишет пачками (раз в минуту)" "S3 API"
        eventCollector -> sessionStore "Пишет события сессии в реальном времени" "Redis (RESP)"

        # LLM-путь: тексты запрашиваются отдельным запросом после рендера блока;
        # из горячего пути генерация НЕ триггерится (см. sequence-generate-texts)
        textGenerator -> llmGateway "Запрос генерации" "REST, JSON/HTTPS"
        llmGateway -> llmProvider "Вызов LLM (PII-scrubbed)" "REST, JSON/HTTPS"
        textGenerator -> recCache "Read/write text:* (единственный писатель)" "Redis (RESP)"
        backendService -> textGenerator "Запрашивает тексты рекомендаций" "REST, JSON/HTTPS"
        textGenerator -> backendService "200: текст или шаблонный fallback" "REST, JSON/HTTPS"

        # Офлайн-контур
        scheduler -> pipeline "Триггер обучения по расписанию" "Airflow"
        # Источники по ADR-009: чеки и заказы синхронизируются 1С→Bitrix каждые 15 мин,
        # каталог — раз в сутки (XML). Пайплайн читает всё из реплики Bitrix MySQL,
        # прямой интеграции с 1С нет — единственный канал к 1С принадлежит монолиту.
        pipeline -> database "Читает заказы, события и каталог" "SQL, batch"
        pipeline -> gaService "Сырые события просмотров" "BigQuery export, batch"
        pipeline -> rawStorage "Читает сырые события" "S3 API"
        pipeline -> featureStore "Читает и пишет user/item features; формирует offline training dataset" "S3/SQL/Redis"
        pipeline -> modelRegistry "Публикует bundle и переключает Production" "MLflow (REST)"
        pipeline -> modelBundleLoader "Уведомляет о смене Production-версии" "REST, JSON/HTTPS"
        pipeline -> recCache "Записывает популярные и трендовые товары" "Redis (RESP)"

        mlServing -> modelRegistry "Загружает Production bundle при старте" "MLflow (REST)"
        modelBundleLoader -> modelRegistry "Загружает Production bundle" "MLflow (REST)"
        mlServing -> sessionStore "Читает события сессии" "Redis (RESP)"
        sessionVectorBuilder -> sessionStore "GET события сессии по sessionId" "Redis (RESP)"
        mlServing -> recCache "Читает остатки и популярные товары" "Redis (RESP)"
        candidateFilter -> recCache "GET остатки/активность SKU" "Redis (RESP)"
        fallbackProvider -> recCache "Читает популярные и трендовые товары" "Redis (RESP)"

        dataEngineer -> scheduler "Настраивает расписание, мониторит запуски" "Airflow/UI"

        # --- Развертывание (PoC: managed cloud, без GPU) ---
        targetEnv = deploymentEnvironment "Cloud — Target (PoC)" {
            deploymentNode "As-Is / текущая инфраструктура" "Сайт + бэкенд + MySQL + приложение" "Cloud" {
                deploymentNode "Online Shop" "Bitrix monolith (сайт+админка)" "PHP/MySQL" {
                    containerInstance backendService
                    containerInstance database
                }
                deploymentNode "Browser" "Браузер покупателя: сайт + JS tracker" "Chrome/Safari/Firefox" {
                    containerInstance webApp
                }
                deploymentNode "Mobile App" "KMP (вне скоупа MVP)" "iOS/Android" {
                    containerInstance mobileApp
                }
            }
            deploymentNode "Target Cloud (managed, без GPU)" "Облако: managed Redis/Kafka/S3, serverless/K8s" "AWS / GCP / Azure (PoC)" {
                deploymentNode "App Service" "Рекомендательная API + тексты + LLM gateway" "K8s / serverless" {
                    containerInstance recApi
                    containerInstance textGenerator
                    containerInstance llmGateway
                }
                deploymentNode "Inference" "ML Serving" "K8s / serverless" {
                    containerInstance mlServing
                }
                deploymentNode "Streaming & Data Lake" "Kafka + S3/Parquet" "Managed" {
                    containerInstance eventCollector
                    containerInstance rawStorage
                }
                deploymentNode "Offline / Jobs" "Airflow + Training Pipeline" "K8s / serverless" {
                    containerInstance scheduler
                    containerInstance pipeline
                }
                deploymentNode "Storage / Cache" "Model Registry + Feature Store + Redis" "Managed/Self-hosted" {
                    containerInstance modelRegistry
                    containerInstance featureStore
                    containerInstance recCache
                    containerInstance sessionStore
                }
            }
        }
    }

    views {

        systemContext onlineShop "shopContext" "Контекст: Интернет-магазин (As-Is)" {
            include *
            autoLayout lr
            title "C4 L1: Интернет-магазин (As-Is)"
        }

        systemContext recommender "recommenderContext" "Контекст: Рекомендательная система (Target)" {
            include *
            # autoLayout lr
            title "C4 L1: Рекомендательная система (Target)"
        }

        systemLandscape "landscape" "Landscape архитектуры" {
            include *
            autoLayout lr
            title "C4 System Landscape"
        }

        container onlineShop "exContainers" "Контейнеры магазина" {
            include *
            autoLayout lr
            title "C4 L2: Контейнеры магазина (As-Is)"
        }

        component mlServing "mlServingComponents" "Компоненты AI Service — ML Serving (основная C3 для ДЗ)" {
            include *
            # autoLayout lr
            title "C4 L3: Компоненты AI Service — ML Serving"
        }

        component recApi "recommendationApiComponents" "Компоненты Recommendation API (дополнительная C3)" {
            include *
            autoLayout lr
            title "C4 L3 (дополнительно): Компоненты Recommendation API"
        }

        dynamic recApi "sequence-get-recommendation" "Пользователь запрашивает рекомендацию" {
            1: customer -> webApp "Открывает сайт (браузер, HTTPS)"
            2: webApp -> backendService "GET страница товара/категории"
            3: backendService -> apiController "POST /v1/get_recommendation — userId ИЛИ sessionId + context"
            4: apiController -> contextBuilder "Нормализация контекста запроса (identity + page)"
            5: apiController -> cacheManager "Read deterministic cache (персонализированные подборки не кэшируются)"
            6: cacheManager -> recCache "GET rec:i2i:{sku}:{modelVersion} / popular:{segment}"
            7: apiController -> mlClient "Request inference при cache miss (одна модель LightFM)"
            8: mlClient -> inferenceController "POST /v1/inference: userId/sessionId + context"
            9: inferenceController -> queryVectorBuilder "Построить query vector: long-term + session"
            10: queryVectorBuilder -> activeModelBundle "Прочитать long-term user vector по userId"
            11: queryVectorBuilder -> sessionVectorBuilder "Построить session vector, если есть события сессии"
            12: sessionVectorBuilder -> sessionStore "GET события сессии по sessionId"
            13: sessionVectorBuilder -> activeModelBundle "Прочитать item-эмбеддинги и вычислить взвешенное среднее"
            14: inferenceController -> fallbackProvider "Альтернативная ветка: нет query vector, пустая/короткая сессия или degraded-режим"
            15: fallbackProvider -> annRetriever "Альтернатива для короткой сессии: item-to-item через данные активной модели"
            16: fallbackProvider -> recCache "Альтернатива при отсутствии данных: GET popular/trends"
            17: inferenceController -> annRetriever "Основной путь: найти кандидатов по query vector"
            18: annRetriever -> activeModelBundle "FAISS top 100–500 по item-эмбеддингам"
            19: inferenceController -> candidateFilter "Основной путь: фильтры и дедуп кандидатов"
            20: candidateFilter -> recCache "GET остатки/активность SKU; исключение купленного и дедуп"
            21: inferenceController -> mlClient "8–20 SKU + modelVersion (скоры остаются внутренними)"
            22: apiController -> cacheManager "Write item-to-item cache"
            23: cacheManager -> recCache "SET rec:i2i:* (TTL до смены версии модели)"
            24: apiController -> responseAssembler "Assemble block (products + recId + modelVersion + cached + generatedAt)"
            25: apiController -> backendService "Response 200 OK — блок рекомендаций (recId, modelVersion, cached, generatedAt)"
            26: backendService -> webApp "Отдаёт страницу (render блок рекомендаций)"
            27: webApp -> eventCollector "События: показы, клики по рекомендациям (JS tracker, fire-and-forget)"
            autoLayout lr
            title "C4 Dynamic: Запрос рекомендаций"
            description "Основной сценарий получения рекомендаций и fallback при недостатке данных."
            properties {
                plantuml.sequenceDiagram true
            }
        }

        dynamic recApi "sequence-generate-texts" "Тексты генерируются отдельным запросом" {
            1: backendService -> textGenerator "GET /texts?recId=... (после рендера блока, отдельный запрос)"
            2: textGenerator -> recCache "GET text:{recId}"
            3: textGenerator -> llmGateway "Cache miss: генерация (sanitized), таймаут 3–5 сек, single-flight на text:{recId}"
            4: llmGateway -> llmProvider "Вызов LLM (PII-scrubbed)"
            5: textGenerator -> recCache "SET text:{recId} (при успехе)"
            6: textGenerator -> backendService "200: сгенерированный текст ИЛИ шаблонный fallback при таймауте/ошибке"
            autoLayout lr
            title "C4 Dynamic: Получение текстов (отдельный запрос)"
            description "Самодостаточный флоу: момент завершения = HTTP-ответ этого запроса, поллинг и статусы не нужны. Cache hit → мгновенный текст. Cache miss → генерация с таймаутом 3–5 сек; при любом исходе 200 (текст или шаблонный fallback). Single-flight: конкурентные запросы за одним text:{recId} не порождают параллельных LLM-вызовов. Горячий путь get_recommendation генерацию не триггерит; блок рендерится с шаблоном, текст подменяется при успехе."
            properties {
                plantuml.sequenceDiagram true
            }
        }

        dynamic mlServing "sequence-publish-model" "Публикация и откат единого model bundle" {
            1: pipeline -> modelRegistry "Candidate v42: полный bundle — user/item-эмбеддинги, FAISS, веса, маппинги и manifest; Production не меняется"
            2: pipeline -> modelRegistry "Проверяет checksum/dimension и проходит release checks; Production = v42"
            3: pipeline -> modelBundleLoader "Webhook: опубликована Production v42"
            4: modelBundleLoader -> modelRegistry "Загружает bundle v42 и проверяет manifest; при ошибке остаётся на v41 и формирует alert"
            5: modelBundleLoader -> activeModelBundle "Атомарно активирует v42; уже выполняемые запросы завершаются на v41"
            6: pipeline -> modelRegistry "Откат — отдельный сценарий: Production = v41"
            7: pipeline -> modelBundleLoader "Webhook отката: Production возвращён на v41"
            8: modelBundleLoader -> modelRegistry "Загружает сохранённый bundle v41 без пересчёта эмбеддингов"
            9: modelBundleLoader -> activeModelBundle "Атомарно активирует v41"
            autoLayout lr
            title "C4 Dynamic: Публикация и откат модели"
            description "Шаги 1-5 — публикация v42; шаги 6-9 — независимый сценарий отката на v41, а не продолжение выката. Training Pipeline переключает Production и уведомляет Model Bundle Loader webhook'ом; при старте ML Serving loader загружает и активирует текущий Production без webhook. Model Registry и его S3 artifact storage владеют полным bundle одной modelVersion: весами LightFM, long-term user- и item-эмбеддингами, FAISS-индексом, маппингами и конфигурацией. Feature Store содержит только входные признаки и не участвует в публикации модели или горячем пути. Loader загружает bundle в память и атомарно заменяет локальные данные активной модели; объект LightFM и predict() не нужны. Во время rolling update поды могут временно использовать разные версии, но каждый — только согласованный bundle. На запросе компоненты независимо читают данные активной модели из памяти; Model Registry не вызывается (ADR-008/010)."
            properties {
                plantuml.sequenceDiagram true
            }
        }

        container recommender "containers" "Контейнеры рекомендательной системы" {
            include *
            # autoLayout lr
            title "C4 L2: Контейнеры рекомендательной системы (Target)"
        }

        deployment onlineShop targetEnv "deployOnlineShop" "Развертывание магазина" {
            include *
            autoLayout lr
            title "C4 Deployment: Интернет-магазин (As-Is)"
        }

        deployment recommender targetEnv "deployRecommender" "Развертывание рекомендательной системы" {
            include *
            autoLayout lr
            title "C4 Deployment: Рекомендательная система (Target)"
        }

        styles {
            element "Group" {
                color #4b7e58
                stroke #5b8e68
                strokeWidth 7
                border dashed
            }

            element "Element" {
                stroke #438dd5
                strokeWidth 7
                shape roundedbox
                height 450
            }
            element "Person" {
                shape Person
                background #08427b
                color #ffffff
                height 600
            }
            element "External" {
                background #999999
                color #ffffff
                stroke #6b6b6b
                height 450
            }
            element "Current System" {
                stroke #f88728
            }
            element "Target System" {
                background #ecf5ff
                stroke #1168bd
                color #0b4884
            }
            element "Database" {
                shape Cylinder
                background #f4c78b
                stroke #b46d1e
                color #2e1b05
            }
            element "InMemory" {
                background #ffffff
            }
        }
    }
}
