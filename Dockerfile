# Builds the SRS server from the source in ./external-repo.
# scripts/build-image.sh sets SDK_VERSION from the SRS global.json, which can require one exact SDK.
ARG SDK_VERSION=10.0
FROM mcr.microsoft.com/dotnet/sdk:${SDK_VERSION} AS build

WORKDIR /src
COPY external-repo/ ./

RUN dotnet publish ./ServerCommandLine/ServerCommandLine.csproj \
        --runtime linux-x64 \
        --output /out \
        --self-contained true \
        --configuration Release \
        /p:PublishReadyToRun=true \
        /p:PublishSingleFile=true \
        /p:DebugType=None \
        /p:DebugSymbols=false \
        /p:IncludeSourceRevisionInInformationalVersion=false

FROM mcr.microsoft.com/dotnet/runtime-deps:10.0-noble-chiseled AS runtime
WORKDIR /app

COPY --from=build --chmod=0755 /out/SRS-Server-Commandline ./SRS-Server-Commandline-Linux

EXPOSE 5002/tcp 5002/udp
ENTRYPOINT ["./SRS-Server-Commandline-Linux"]
