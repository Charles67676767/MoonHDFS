FROM eclipse-temurin:11-jdk-jammy@sha256:fa06af5287b6a06f90151cc8f1cedd3572616bba9ce73c0adc9f0591f4a9dba8
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev libssl-dev python3 curl ca-certificates tar && apt-get clean
ENV MOONBIT_INSTALL_VERSION=1.0.0-rc1+3c0520448
RUN curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
ENV PATH=/root/.moon/bin:${PATH}
COPY docker/hadoop-3.4.2.tar.gz /tmp/hadoop.tar.gz
RUN echo '79a383e156022d6690da359120b25db8146452265d92a4e890d9ea78c2078a01b661daf78163ee9b4acef7106b01fd5c8d1a55f7ad284f88b31ab3f402ae3acf  /tmp/hadoop.tar.gz' | sha512sum --check && tar -xzf /tmp/hadoop.tar.gz -C /opt
ENV HADOOP_HOME=/opt/hadoop-3.4.2
WORKDIR /workspace
