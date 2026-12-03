# syntax=docker/dockerfile:1

FROM eclipse-temurin:21-jdk-alpine AS builder
WORKDIR /app

# GNU wget + unzip ensure Apache Maven Wrapper (only-script) works reliably on Alpine
RUN apk add --no-cache wget unzip

COPY mvnw pom.xml ./
COPY .mvn .mvn
RUN sed -i 's/\r$//' mvnw && chmod +x mvnw && ./mvnw -B dependency:go-offline

COPY src src
RUN ./mvnw -B clean package -DskipTests \
    && cp target/resonantia-api-*.jar /app/app.jar

FROM eclipse-temurin:21-jre-alpine AS runtime
WORKDIR /app

RUN addgroup -S resonantia && adduser -S -G resonantia resonantia
COPY --from=builder --chown=resonantia:resonantia /app/app.jar /app/app.jar

USER resonantia
EXPOSE 8080

ENTRYPOINT ["java", "-XX:+UseContainerSupport", "-XX:MaxRAMPercentage=75.0", "-jar", "/app/app.jar"]
